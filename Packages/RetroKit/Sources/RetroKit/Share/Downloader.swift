import Foundation

public struct TransferProgress: Sendable, Equatable {
    public var bytesDone: Int64
    public var bytesTotal: Int64
    public var bytesPerSecond: Double

    public var fraction: Double { bytesTotal > 0 ? min(1, Double(bytesDone) / Double(bytesTotal)) : 0 }
    public var secondsLeft: Double? {
        bytesPerSecond > 1 ? Double(bytesTotal - bytesDone) / bytesPerSecond : nil
    }
}

/// Copies a file off a share in parallel chunks. The copy is checked before it is handed over, and a
/// failed or cancelled copy leaves nothing behind.
public enum Downloader {
    public static let defaultChunk = 4 << 20

    /// Whole file into memory, for cartridge games. Refuses anything larger than `limit`.
    public static func data(from client: ShareClient, path: String, limit: Int64 = 256 << 20,
                            chunk: Int = defaultChunk, parallel: Int = 4,
                            progress: (@Sendable (TransferProgress) -> Void)? = nil) async throws -> Data {
        let before = try await client.stat(path)
        guard before.size <= limit else { throw ShareError.other("\(before.name) is too large to hold in memory (\(before.size) bytes).") }
        let total = Int(before.size)
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: max(total, 1), alignment: 16)
        let box = PointerBox(buffer)
        do {
            try await fetch(client: client, path: path, size: before.size, chunk: chunk, parallel: parallel, progress: progress) { offset, part in
                part.withUnsafeBytes { raw in
                    if let base = raw.baseAddress { (box.pointer + Int(offset)).copyMemory(from: base, byteCount: raw.count) }
                }
            }
            try await confirmUnchanged(client, path, before)
        } catch {
            buffer.deallocate()
            throw error
        }
        return Data(bytesNoCopy: buffer, count: total, deallocator: .custom { p, _ in p.deallocate() })
    }

    /// Whole file to local storage, for disc games.
    public static func file(from client: ShareClient, path: String, to destination: URL,
                            chunk: Int = defaultChunk, parallel: Int = 4,
                            progress: (@Sendable (TransferProgress) -> Void)? = nil) async throws {
        let before = try await client.stat(path)
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(destination.path, O_CREAT | O_RDWR | O_TRUNC, 0o644)
        guard fd >= 0 else { throw ShareError.other("Couldn't create \(destination.lastPathComponent) on the Apple TV.") }
        var ok = false
        defer {
            close(fd)
            if !ok { try? fm.removeItem(at: destination) }
        }
        if ftruncate(fd, off_t(before.size)) != 0 {
            throw errno == ENOSPC ? ShareError.diskFull : ShareError.other("Couldn't reserve space for \(destination.lastPathComponent).")
        }
        let failed = FailureBox()
        try await fetch(client: client, path: path, size: before.size, chunk: chunk, parallel: parallel, progress: progress) { offset, part in
            part.withUnsafeBytes { raw in
                var written = 0
                while written < raw.count {
                    let n = pwrite(fd, raw.baseAddress! + written, raw.count - written, off_t(offset) + off_t(written))
                    if n <= 0 { failed.set(errno == ENOSPC ? .diskFull : .other("Writing to the Apple TV's storage failed.")); return }
                    written += n
                }
            }
        }
        if let error = failed.error { throw error }
        try await confirmUnchanged(client, path, before)
        let size = ((try? fm.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber)?.int64Value ?? -1
        guard size == before.size else { throw ShareError.sizeMismatch(expected: before.size, actual: size) }
        ok = true
    }

    private static func confirmUnchanged(_ client: ShareClient, _ path: String, _ before: ShareEntry) async throws {
        let after = try await client.stat(path)
        if after.size != before.size || after.modified != before.modified { throw ShareError.changedDuringCopy(before.name) }
    }

    private static func fetch(client: ShareClient, path: String, size: Int64, chunk: Int, parallel: Int,
                              progress: (@Sendable (TransferProgress) -> Void)?,
                              sink: @escaping @Sendable (Int64, Data) -> Void) async throws {
        let meter = Meter(total: size)
        progress?(await meter.snapshot())
        guard size > 0 else { return }
        var offsets: [Int64] = []
        var o: Int64 = 0
        while o < size { offsets.append(o); o += Int64(chunk) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            var next = 0
            func add() {
                guard next < offsets.count else { return }
                let offset = offsets[next]
                next += 1
                group.addTask {
                    try Task.checkCancellation()
                    let want = Int(min(Int64(chunk), size - offset))
                    var got = 0
                    while got < want {
                        let part = try await client.read(path, offset: offset + Int64(got), length: want - got)
                        if part.isEmpty { throw ShareError.sizeMismatch(expected: size, actual: offset + Int64(got)) }
                        sink(offset + Int64(got), part)
                        got += part.count
                        let snap = await meter.add(part.count)
                        progress?(snap)
                        try Task.checkCancellation()
                    }
                }
            }
            for _ in 0..<max(1, parallel) { add() }
            while try await group.next() != nil { add() }
        }
    }

    private actor Meter {
        let total: Int64
        var done: Int64 = 0
        var marks: [(Date, Int64)] = []
        init(total: Int64) { self.total = total }

        func snapshot() -> TransferProgress { TransferProgress(bytesDone: done, bytesTotal: total, bytesPerSecond: 0) }

        func add(_ n: Int) -> TransferProgress {
            done += Int64(n)
            let now = Date()
            marks.append((now, done))
            while let first = marks.first, now.timeIntervalSince(first.0) > 3, marks.count > 2 { marks.removeFirst() }
            var rate = 0.0
            if let first = marks.first, now.timeIntervalSince(first.0) > 0.05 {
                rate = Double(done - first.1) / now.timeIntervalSince(first.0)
            }
            return TransferProgress(bytesDone: done, bytesTotal: total, bytesPerSecond: rate)
        }
    }

    private final class PointerBox: @unchecked Sendable {
        let pointer: UnsafeMutableRawPointer
        init(_ p: UnsafeMutableRawPointer) { pointer = p }
    }

    private final class FailureBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: ShareError?
        var error: ShareError? { lock.lock(); defer { lock.unlock() }; return stored }
        func set(_ e: ShareError) { lock.lock(); if stored == nil { stored = e }; lock.unlock() }
    }
}
