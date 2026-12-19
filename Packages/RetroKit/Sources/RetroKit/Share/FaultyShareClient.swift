import Foundation

/// Wraps another client and breaks it on purpose. Tests use it to pull the cable mid-write, fill the
/// disk and make the share read-only; the app's debug menu can use it to rehearse the same failures.
public final class FaultyShareClient: ShareClient, @unchecked Sendable {
    public enum Fault: Sendable, Equatable {
        case offline                       // every call fails with connectionLost
        case readOnly                      // writes, moves, removes and mkdir fail
        case diskFull                      // writes fail with diskFull
        case failWrites(after: Int)        // the next N writes work, then the connection drops mid-write
        case failMoves(after: Int)         // the next N moves work, then the connection drops
        case truncateWrites(to: Int)       // a write stores only the first N bytes, then the connection drops
        case slow(seconds: Double)
        case refuseFolder(String)          // listing this one folder fails with accessDenied
    }

    private let inner: ShareClient
    private let lock = NSLock()
    private var faults: [Fault] = []
    public private(set) var writeCount = 0
    public private(set) var moveCount = 0
    public private(set) var readCount = 0

    public init(_ inner: ShareClient) { self.inner = inner }

    /// Counts in a fault ("after N") start from this call.
    public func set(_ faults: Fault...) { lock.withLock { self.faults = faults; writeCount = 0; moveCount = 0 } }
    public func clear() { lock.withLock { faults = [] } }

    private func current() -> [Fault] { lock.withLock { faults } }

    private func gate(write: Bool) async throws {
        for fault in current() {
            switch fault {
            case .offline: throw ShareError.connectionLost
            case .readOnly: if write { throw ShareError.readOnly }
            case .slow(let s): try await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
            default: break
            }
        }
    }

    public func list(_ path: String) async throws -> [ShareEntry] {
        try await gate(write: false)
        for fault in current() { if case .refuseFolder(let folder) = fault, SharePath.normalize(path) == SharePath.normalize(folder) { throw ShareError.accessDenied(path) } }
        return try await inner.list(path)
    }
    public func stat(_ path: String) async throws -> ShareEntry { try await gate(write: false); return try await inner.stat(path) }
    public func read(_ path: String, offset: Int64, length: Int) async throws -> Data {
        try await gate(write: false)
        lock.withLock { readCount += 1 }
        return try await inner.read(path, offset: offset, length: length)
    }

    public func write(_ path: String, data: Data) async throws {
        try await gate(write: true)
        let n: Int = lock.withLock { writeCount += 1; return writeCount }
        for fault in current() {
            switch fault {
            case .diskFull: throw ShareError.diskFull
            case .failWrites(let after) where n > after:
                throw ShareError.connectionLost
            case .truncateWrites(let keep):
                try await inner.write(path, data: data.prefix(keep))
                throw ShareError.connectionLost
            default: break
            }
        }
        try await inner.write(path, data: data)
    }

    public func move(_ from: String, to: String) async throws {
        try await gate(write: true)
        let n: Int = lock.withLock { moveCount += 1; return moveCount }
        for fault in current() {
            if case .failMoves(let after) = fault, n > after { throw ShareError.connectionLost }
        }
        try await inner.move(from, to: to)
    }

    public func remove(_ path: String) async throws { try await gate(write: true); try await inner.remove(path) }
    public func makeDirectory(_ path: String) async throws { try await gate(write: true); try await inner.makeDirectory(path) }
    public func freeSpace() async throws -> Int64? { try await gate(write: false); return try await inner.freeSpace() }
}
