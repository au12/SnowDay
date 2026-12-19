import XCTest
@testable import RetroKit

final class ShareTests: XCTestCase {
    func testPaths() {
        XCTAssertEqual(SharePath.normalize("\\roms//snes/./a.sfc"), "roms/snes/a.sfc")
        XCTAssertEqual(SharePath.join("roms/", "/snes"), "roms/snes")
        XCTAssertEqual(SharePath.parent("roms/snes/a.sfc"), "roms/snes")
        XCTAssertEqual(SharePath.name("roms/snes/a.sfc"), "a.sfc")
        XCTAssertEqual(SharePath.ext("Game (USA).Z64"), "z64")
        XCTAssertEqual(SharePath.stem("Game (USA) v1.1.z64"), "Game (USA) v1.1")
        XCTAssertEqual(SharePath.ext(".hidden"), "")
        XCTAssertTrue(SharePath.escapes("roms/../../etc"))
    }

    func testLocalClientBasics() async throws {
        let dir = tempDir("local")
        let share = LocalShareClient(root: dir)
        try await share.makeDirectory("a/b/c")
        try await share.write("a/b/c/file.bin", data: bytes("0123456789"))
        let stat = try await share.stat("a/b/c/file.bin")
        XCTAssertEqual(stat.size, 10)
        XCTAssertFalse(stat.isDirectory)
        let middle = try await share.read("a/b/c/file.bin", offset: 3, length: 4)
        XCTAssertEqual(middle, bytes("3456"))
        let tail = try await share.read("a/b/c/file.bin", offset: 8, length: 100)
        XCTAssertEqual(tail, bytes("89"))
        try await share.move("a/b/c/file.bin", to: "a/moved.bin")
        let listed = try await share.list("a").map { $0.name }.sorted()
        XCTAssertEqual(listed, ["b", "moved.bin"])
        do { try await share.move("a/moved.bin", to: "a/b"); XCTFail() } catch let e as ShareError { XCTAssertEqual(e, .alreadyExists("a/b")) }
        do { _ = try await share.stat("nope"); XCTFail() } catch let e as ShareError { XCTAssertEqual(e, .notFound("nope")) }
        do { _ = try await share.list("../.."); XCTFail() } catch let e as ShareError { XCTAssertEqual(e, .accessDenied("../..")) }
        try await share.remove("a/moved.bin")
        let exists = try await share.exists("a/moved.bin")
        XCTAssertFalse(exists)
        let writable = await share.canWrite(in: "saves")
        XCTAssertTrue(writable)
    }

    func testWalkSkipsHiddenAndSystemFolders() async throws {
        let dir = tempDir("walk")
        let share = LocalShareClient(root: dir)
        for path in ["snes/a.sfc", "snes/sub/b.sfc", ".Trash/c.sfc", "@eaDir/d.sfc", "Snow Day/.history/e.srm.1"] {
            try await share.makeDirectory(SharePath.parent(path))
            try await share.write(path, data: bytes("x"))
        }
        var seen: [String] = []
        try await share.walk("") { seen.append($0.path) }
        XCTAssertEqual(seen.sorted(), ["snes/a.sfc", "snes/sub/b.sfc"])
    }

    func testDownloadToFileInParallelChunks() async throws {
        let dir = tempDir("dl")
        let share = LocalShareClient(root: dir)
        let payload = randomData(5 * 1024 * 1024 + 123, seed: 3)
        try await share.write("disc.iso", data: payload)
        let out = tempDir("out").appendingPathComponent("session/disc.iso")
        let seen = Box<[TransferProgress]>([])
        try await Downloader.file(from: share, path: "disc.iso", to: out, chunk: 256 * 1024, parallel: 4) { p in seen.mutate { $0.append(p) } }
        XCTAssertEqual(try Data(contentsOf: out), payload)
        let last = seen.value.max { $0.bytesDone < $1.bytesDone }
        XCTAssertEqual(last?.bytesDone, Int64(payload.count))
        XCTAssertEqual(last?.fraction, 1)
        XCTAssertGreaterThan(seen.value.count, 10)
    }

    func testDownloadToMemory() async throws {
        let dir = tempDir("mem")
        let share = LocalShareClient(root: dir)
        let payload = randomData(3_000_001, seed: 9)
        try await share.write("cart.z64", data: payload)
        let data = try await Downloader.data(from: share, path: "cart.z64", chunk: 100_000, parallel: 3)
        XCTAssertEqual(data, payload)
        let empty = Data()
        try await share.write("empty.sav", data: empty)
        let none = try await Downloader.data(from: share, path: "empty.sav")
        XCTAssertEqual(none.count, 0)
        do { _ = try await Downloader.data(from: share, path: "cart.z64", limit: 1000); XCTFail() } catch {}
    }

    func testFailedDownloadLeavesNothingBehind() async throws {
        let dir = tempDir("fail")
        let faulty = FaultyShareClient(LocalShareClient(root: dir))
        try await faulty.write("disc.bin", data: randomData(2_000_000))
        let out = tempDir("out").appendingPathComponent("disc.bin")
        let task = Task {
            try await Downloader.file(from: faulty, path: "disc.bin", to: out, chunk: 50_000, parallel: 2) { p in
                if p.bytesDone > 300_000 { faulty.set(.offline) }
            }
        }
        do { try await task.value; XCTFail("should have failed") } catch let e as ShareError { XCTAssertEqual(e, .connectionLost) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    }

    func testCancelledDownloadLeavesNothingBehind() async throws {
        let dir = tempDir("cancel")
        let faulty = FaultyShareClient(LocalShareClient(root: dir))
        try await faulty.write("disc.bin", data: randomData(4_000_000))
        faulty.set(.slow(seconds: 0.02))
        let out = tempDir("out").appendingPathComponent("disc.bin")
        let task = Task { try await Downloader.file(from: faulty, path: "disc.bin", to: out, chunk: 50_000, parallel: 2) }
        try await Task.sleep(nanoseconds: 150_000_000)
        task.cancel()
        do { try await task.value; XCTFail("should have been cancelled") } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    }

    func testFileThatChangesDuringTheCopyIsRejected() async throws {
        let dir = tempDir("change")
        let share = LocalShareClient(root: dir)
        try await share.write("disc.bin", data: randomData(1_000_000))
        let out = tempDir("out").appendingPathComponent("disc.bin")
        let fired = Box(false)
        do {
            try await Downloader.file(from: share, path: "disc.bin", to: out, chunk: 100_000, parallel: 1) { p in
                if p.bytesDone > 500_000, !fired.value {
                    fired.mutate { $0 = true }
                    try? randomData(1_000_001, seed: 5).write(to: dir.appendingPathComponent("disc.bin"))
                }
            }
            XCTFail("should have noticed")
        } catch let e as ShareError {
            if case .changedDuringCopy = e {} else if case .sizeMismatch = e {} else { XCTFail("\(e)") }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    }

    func testChecksums() {
        XCTAssertEqual(CRC32.hex(CRC32.checksum(bytes("123456789"))), "CBF43926")
        XCTAssertEqual(MD5.hex(bytes("")), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(MD5.hex(bytes("The quick brown fox jumps over the lazy dog")), "9e107d9d372bb6826bd81d3542a419d6")
        XCTAssertEqual(MD5.hex(randomData(1000, seed: 0)).count, 32)
    }
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T { lock.withLock { stored } }
    func mutate(_ body: (inout T) -> Void) { lock.withLock { body(&stored) } }
}
