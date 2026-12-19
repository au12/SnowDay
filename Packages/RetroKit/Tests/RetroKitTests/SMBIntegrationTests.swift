import XCTest
#if canImport(Glibc)
import Glibc
#endif
@testable import RetroKit

/// Runs against a real Samba server (scripts/samba-test-server.sh). Skipped when SMB_TEST_HOST isn't set.
final class SMBIntegrationTests: XCTestCase {
    struct Server {
        let host: String, port: Int, user: String, password: String, files: URL, control: String, tiny: Bool
    }

    static var server: Server? {
        let env = ProcessInfo.processInfo.environment
        guard let host = env["SMB_TEST_HOST"], let port = Int(env["SMB_TEST_PORT"] ?? "") else { return nil }
        return Server(host: host, port: port, user: env["SMB_TEST_USER"] ?? "", password: env["SMB_TEST_PASSWORD"] ?? "",
                      files: URL(fileURLWithPath: env["SMB_TEST_FILES"] ?? "/nonexistent"), control: env["SMB_TEST_CONTROL"] ?? "",
                      tiny: env["SMB_TEST_TINY"] == "1")
    }

    func server() throws -> Server {
        guard let s = SMBIntegrationTests.server else { throw XCTSkip("no Samba test server (set SMB_TEST_HOST)") }
        return s
    }

    /// Signs in as the test user unless `guest` is set.
    func client(_ share: String, folder: String = "", user: String? = nil, password: String? = nil, guest: Bool = false, connections: Int = 4) throws -> SMBShareClient {
        let s = try server()
        let name = guest ? nil : (user ?? s.user)
        let secret = guest ? nil : (password ?? s.password)
        return SMBShareClient(address: ShareAddress(host: s.host, port: s.port, share: share, folder: folder, user: name),
                              password: secret, connections: connections, timeout: 8)
    }

    func control(_ command: String) throws {
        let s = try server()
        // system() rather than Process: waiting on a Process from a concurrency thread can hang on Linux.
        let status = system("/bin/bash '\(s.control)' \(command) >/dev/null 2>&1")
        XCTAssertEqual(status, 0, "samba-test-server.sh \(command)")
    }

    func unique(_ name: String = "t") -> String { "\(name)-\(UUID().uuidString.prefix(8))" }

    func testListsShares() async throws {
        let s = try server()
        let shares = try await SMBShareClient.shares(host: s.host, port: s.port, user: s.user, password: s.password)
        XCTAssertTrue(shares.contains("games"), "\(shares)")
        XCTAssertTrue(shares.contains("readonly"))
        XCTAssertFalse(shares.contains { $0.hasSuffix("$") })
    }

    /// Known limit: libsmb2 signs the tree connect on SMB 3.1.1 even for a guest session, which has no key,
    /// so a current Samba server refuses guests. Either outcome is accepted here; what must not happen is a
    /// hang or an unclear error.
    func testGuestIsRefusedCleanlyOrWorks() async throws {
        let share = try client("games", guest: true)
        do {
            _ = try await share.list("")
        } catch let e as ShareError {
            if case .accessDenied = e {} else { XCTFail("expected access denied, got \(e)") }
        }
    }

    func testFilesAndFolders() async throws {
        let share = try client("games", folder: unique("basic"))
        try await share.makeDirectory("roms/snes/deep")
        try await share.makeDirectory("roms/snes/deep")            // twice is fine
        let payload = randomData(300_000, seed: 11)
        try await share.write("roms/snes/deep/game.sfc", data: payload)
        let stat = try await share.stat("roms/snes/deep/game.sfc")
        XCTAssertEqual(stat.size, 300_000)
        XCTAssertFalse(stat.isDirectory)
        XCTAssertNotNil(stat.modified)
        let middle = try await share.read("roms/snes/deep/game.sfc", offset: 1000, length: 5000)
        XCTAssertEqual(middle, payload.subdata(in: 1000..<6000))
        let tail = try await share.read("roms/snes/deep/game.sfc", offset: 299_000, length: 5000)
        XCTAssertEqual(tail, payload.subdata(in: 299_000..<300_000))
        let all = try await share.readAll("roms/snes/deep/game.sfc")
        XCTAssertEqual(all, payload)
        let listed = try await share.list("roms/snes")
        XCTAssertEqual(listed.map { $0.name }, ["deep"])
        XCTAssertTrue(listed[0].isDirectory)
        try await share.move("roms/snes/deep/game.sfc", to: "roms/renamed.sfc")
        do { _ = try await share.stat("roms/snes/deep/game.sfc"); XCTFail() } catch let e as ShareError {
            if case .notFound = e {} else { XCTFail("\(e)") }
        }
        try await share.write("roms/other.sfc", data: bytes("x"))
        do { try await share.move("roms/other.sfc", to: "roms/renamed.sfc"); XCTFail("rename must not replace") } catch let e as ShareError {
            if case .alreadyExists = e {} else { XCTFail("\(e)") }
        }
        let still = try await share.readAll("roms/renamed.sfc")
        XCTAssertEqual(still, payload)
        try await share.remove("roms/renamed.sfc")
        let exists = try await share.exists("roms/renamed.sfc")
        XCTAssertFalse(exists)
        let free = try await share.freeSpace()
        XCTAssertGreaterThan(free ?? 0, 0)
        let writable = await share.canWrite(in: "Snow Day")
        XCTAssertTrue(writable)
        await share.disconnect()
    }

    func testOddFileNames() async throws {
        let share = try client("games", folder: unique("names"))
        try await share.makeDirectory("")
        let names = [
            "Pokémon – Édition Spéciale (Japan) [T+Eng] 100%.gba",
            "名探偵 コナン.sfc",
            "emoji 🎮 game.gb",
            "semi;colon & ampersand, comma + plus = equals.smc",
            "apostrophe's and (parens) and #hash and @at and ~tilde.nes",
            "dots.in.the..name.v1.2.z64",
            String(repeating: "long name ", count: 20) + ".iso",
            "UPPER and lower.CUE",
        ]
        for (i, name) in names.enumerated() {
            try await share.write(name, data: bytes("file \(i)"))
        }
        let listed = try await share.list("").map { $0.name }
        for (i, name) in names.enumerated() {
            XCTAssertTrue(listed.contains(name), "missing from the listing: \(name)")
            let back = try await share.readAll(name)
            XCTAssertEqual(back, bytes("file \(i)"), name)
            let stat = try await share.stat(name)
            XCTAssertEqual(stat.name, name)
        }
        try await share.makeDirectory("Folder with spaces/ネスト")
        try await share.write("Folder with spaces/ネスト/セーブ.srm", data: bytes("nested"))
        var walked: [String] = []
        try await share.walk("Folder with spaces") { walked.append($0.path) }
        XCTAssertEqual(walked, ["Folder with spaces/ネスト/セーブ.srm"])
        await share.disconnect()
    }

    func testPasswordProtectedShare() async throws {
        let s = try server()
        let good = try client("private", user: s.user, password: s.password)
        let folder = unique("auth")
        try await good.makeDirectory(folder)
        try await good.write("\(folder)/ok.txt", data: bytes("ok"))
        let back = try await good.readAll("\(folder)/ok.txt")
        XCTAssertEqual(back, bytes("ok"))
        await good.disconnect()

        let bad = try client("private", user: s.user, password: "wrong password")
        do { _ = try await bad.list(""); XCTFail("wrong password was accepted") } catch let e as ShareError {
            if case .accessDenied = e {} else { XCTFail("expected access denied, got \(e)") }
        }
        let guest = try client("private", guest: true)
        do { _ = try await guest.list(""); XCTFail("guest got into a private share") } catch let e as ShareError {
            if case .accessDenied = e {} else { XCTFail("expected access denied, got \(e)") }
        }
    }

    func testReadOnlyShare() async throws {
        let share = try client("readonly")
        let hello = try await share.readAll("hello.txt")
        XCTAssertEqual(String(decoding: hello, as: UTF8.self), "read-only file\n")
        do { try await share.write("new.txt", data: bytes("x")); XCTFail("wrote to a read-only share") } catch let e as ShareError {
            XCTAssertTrue(e == .readOnly || { if case .accessDenied = e { return true }; return false }(), "\(e)")
        }
        let writable = await share.canWrite(in: "Snow Day")
        XCTAssertFalse(writable)
        await share.disconnect()
    }

    func testParallelDownloadOfALargeFile() async throws {
        let s = try server()
        let name = unique("disc") + ".iso"
        let payload = randomData(48 * 1024 * 1024 + 4321, seed: 21)
        try payload.write(to: s.files.appendingPathComponent("games/\(name)"))
        let share = try client("games")
        let out = tempDir("smb-out").appendingPathComponent(name)
        let progress = Box<[TransferProgress]>([])
        let started = Date()
        try await Downloader.file(from: share, path: name, to: out, chunk: 4 << 20, parallel: 4) { p in progress.mutate { $0.append(p) } }
        let seconds = Date().timeIntervalSince(started)
        let copied = try Data(contentsOf: out)
        XCTAssertEqual(copied.count, payload.count)
        XCTAssertEqual(CRC32.checksum(copied), CRC32.checksum(payload))
        XCTAssertEqual(progress.value.map { $0.bytesDone }.max(), Int64(payload.count))
        print("SMB download: \(payload.count / (1 << 20)) MB in \(String(format: "%.2f", seconds)) s")
        let inMemory = try await Downloader.data(from: share, path: name, chunk: 4 << 20, parallel: 4)
        XCTAssertEqual(CRC32.checksum(inMemory), CRC32.checksum(payload))
        await share.disconnect()
    }

    func testServerDropsMidDownloadAndComesBack() async throws {
        let s = try server()
        let name = unique("drop") + ".bin"
        try randomData(24 * 1024 * 1024, seed: 5).write(to: s.files.appendingPathComponent("games/\(name)"))
        let share = try client("games")
        let out = tempDir("smb-drop").appendingPathComponent(name)
        let stopped = Box(false)
        do {
            try await Downloader.file(from: share, path: name, to: out, chunk: 1 << 20, parallel: 2) { p in
                if p.bytesDone > 6 << 20, !stopped.value {
                    stopped.mutate { $0 = true }
                    try? self.control("stop")
                }
            }
            XCTFail("the download should have failed")
        } catch let e as ShareError {
            XCTAssertTrue(e.isConnectivity, "expected a connection error, got \(e)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), "a partial copy was left behind")
        do { _ = try await share.list(""); XCTFail("server is down") } catch let e as ShareError { XCTAssertTrue(e.isConnectivity, "\(e)") }
        try control("resume")
        let listed = try await share.list("")
        XCTAssertTrue(listed.contains { $0.name == name }, "the client should reconnect by itself")
        try await Downloader.file(from: share, path: name, to: out, chunk: 1 << 20, parallel: 2)
        XCTAssertEqual((try Data(contentsOf: out)).count, 24 * 1024 * 1024)
        await share.disconnect()
    }

    func testSavesSurviveAServerOutage() async throws {
        let s = try server()
        let folder = unique("vault")
        let share = try client("games", folder: folder)
        let vault = SaveVault(root: "Snow Day", local: tempDir("smb-vault"), debounce: 0.05)
        await vault.attach(share)
        let key = SaveKey(folder: "saves/n64/comet-kart", name: "battery.eep")
        await vault.record(key, data: bytes("lap record 1"))
        var status = await vault.flush()
        XCTAssertEqual(status.pending, 0, "\(String(describing: status.lastError))")
        let onDisk = s.files.appendingPathComponent("games/\(folder)/Snow Day/saves/n64/comet-kart/battery.eep")
        XCTAssertEqual(try Data(contentsOf: onDisk), bytes("lap record 1"))

        try control("stop")
        await vault.record(key, data: bytes("lap record 2, server unplugged"))
        status = await vault.flush()
        XCTAssertEqual(status.pending, 1)
        XCTAssertTrue(status.lastError?.isConnectivity ?? false, "\(String(describing: status.lastError))")
        XCTAssertEqual(try Data(contentsOf: onDisk), bytes("lap record 1"), "the old save is untouched")
        let offline = try await vault.restore(key)
        XCTAssertEqual(offline?.source, .waitingCopy)

        try control("resume")
        status = await vault.flush()
        XCTAssertEqual(status.pending, 0, "\(String(describing: status.lastError))")
        XCTAssertEqual(try Data(contentsOf: onDisk), bytes("lap record 2, server unplugged"))
        let versions = try await vault.versions(of: key)
        XCTAssertEqual(versions.count, 1)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: onDisk.deletingLastPathComponent().path)
        XCTAssertFalse(leftovers.contains { $0.contains(".part-") }, "\(leftovers)")

        // A second Apple TV with nothing local sees the same save.
        let other = SaveVault(root: "Snow Day", local: tempDir("smb-vault-2"), debounce: 0.05)
        await other.attach(try client("games", folder: folder))
        let seen = try await other.restore(key)
        XCTAssertEqual(seen?.data, bytes("lap record 2, server unplugged"))
        await share.disconnect()
    }

    func testFullDisk() async throws {
        let s = try server()
        guard s.tiny else { throw XCTSkip("the tiny share isn't mounted here") }
        let share = try client("tiny")
        let vault = SaveVault(root: "Snow Day", local: tempDir("smb-full"), debounce: 0.05)
        await vault.attach(share)
        let key = SaveKey(folder: "saves/ps1/harbor-heist", name: "card-1.mcd")
        await vault.record(key, data: randomData(128 * 1024, seed: 1))
        var status = await vault.flush()
        XCTAssertEqual(status.pending, 0, "\(String(describing: status.lastError))")
        // Fill what's left of the 2 MB disk from the server's side.
        let filler = s.files.appendingPathComponent("tiny/filler.bin")
        FileManager.default.createFile(atPath: filler.path, contents: nil)
        let handle = try FileHandle(forWritingTo: filler)
        let block = randomData(64 * 1024, seed: 2)
        for _ in 0..<64 { do { try handle.write(contentsOf: block) } catch { break } }
        try? handle.close()
        let newer = randomData(128 * 1024, seed: 3)
        await vault.record(key, data: newer)
        status = await vault.flush()
        XCTAssertEqual(status.pending, 1)
        XCTAssertEqual(status.lastError, .diskFull, "\(String(describing: status.lastError))")
        let live = s.files.appendingPathComponent("tiny/Snow Day/saves/ps1/harbor-heist/card-1.mcd")
        XCTAssertEqual(try Data(contentsOf: live), randomData(128 * 1024, seed: 1), "the old card is still whole")
        try FileManager.default.removeItem(at: filler)
        status = await vault.flush()
        XCTAssertEqual(status.pending, 0, "\(String(describing: status.lastError))")
        XCTAssertEqual(try Data(contentsOf: live), newer)
        await share.disconnect()
    }
}
