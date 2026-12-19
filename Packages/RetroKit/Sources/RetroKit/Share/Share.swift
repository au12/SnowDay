import Foundation

/// One file or folder on a share. `path` is relative to the client's root, uses "/" and has no leading slash.
public struct ShareEntry: Sendable, Hashable, Codable {
    public var path: String
    public var isDirectory: Bool
    public var size: Int64
    public var modified: Date?

    public init(path: String, isDirectory: Bool, size: Int64, modified: Date?) {
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
        self.modified = modified
    }

    public var name: String { SharePath.name(path) }
}

public enum ShareError: Error, Equatable, Sendable {
    case notFound(String)
    case accessDenied(String)
    case readOnly
    case diskFull
    case connectionLost
    case timedOut
    case cancelled
    case alreadyExists(String)
    case sizeMismatch(expected: Int64, actual: Int64)
    case changedDuringCopy(String)
    case other(String)

    /// The server could not be reached or stopped answering. These are worth retrying later.
    public var isConnectivity: Bool {
        switch self {
        case .connectionLost, .timedOut: return true
        default: return false
        }
    }

    /// Plain words for the interface and the log.
    public var plainDescription: String {
        switch self {
        case .notFound(let p): return "\"\(p)\" isn't on the share any more."
        case .accessDenied(let p): return "The share refused access to \"\(p)\". Check the user name, password and share permissions."
        case .readOnly: return "This share is read-only."
        case .diskFull: return "The share is full."
        case .connectionLost: return "The connection to the server dropped."
        case .timedOut: return "The server stopped answering."
        case .cancelled: return "Cancelled."
        case .alreadyExists(let p): return "\"\(p)\" already exists."
        case .sizeMismatch(let e, let a): return "The copy is the wrong size (\(a) bytes, expected \(e))."
        case .changedDuringCopy(let p): return "\"\(p)\" changed on the share while it was being copied."
        case .other(let m): return m
        }
    }
}

/// Everything the app needs from a file server. SMB is one implementation; a local folder is another
/// (used by tests and by the simulator), so nothing above this protocol knows about SMB.
public protocol ShareClient: Sendable {
    func list(_ path: String) async throws -> [ShareEntry]
    func stat(_ path: String) async throws -> ShareEntry
    /// Reads up to `length` bytes at `offset`. Short only at the end of the file.
    func read(_ path: String, offset: Int64, length: Int) async throws -> Data
    /// Creates or replaces the whole file.
    func write(_ path: String, data: Data) async throws
    /// Renames. Fails with `.alreadyExists` when the destination exists.
    func move(_ from: String, to: String) async throws
    func remove(_ path: String) async throws
    /// Creates the folder and any missing parents. Succeeds when it already exists.
    func makeDirectory(_ path: String) async throws
    /// Free bytes on the share, when the server reports it.
    func freeSpace() async throws -> Int64?
}

public extension ShareClient {
    func exists(_ path: String) async throws -> Bool {
        do { _ = try await stat(path); return true } catch ShareError.notFound { return false }
    }

    func statIfPresent(_ path: String) async throws -> ShareEntry? {
        do { return try await stat(path) } catch ShareError.notFound { return nil }
    }

    func readAll(_ path: String, chunk: Int = 1 << 20) async throws -> Data {
        let entry = try await stat(path)
        var data = Data(capacity: Int(entry.size))
        var offset: Int64 = 0
        while offset < entry.size {
            try Task.checkCancellation()
            let part = try await read(path, offset: offset, length: min(chunk, Int(entry.size - offset)))
            if part.isEmpty { break }
            data.append(part)
            offset += Int64(part.count)
        }
        if Int64(data.count) != entry.size { throw ShareError.sizeMismatch(expected: entry.size, actual: Int64(data.count)) }
        return data
    }

    func listIfPresent(_ path: String) async throws -> [ShareEntry] {
        do { return try await list(path) } catch ShareError.notFound { return [] }
    }

    /// True when a file can be created and removed in `folder`. Used at setup to find a read-only share.
    func canWrite(in folder: String) async -> Bool {
        let probe = SharePath.join(folder, ".write-test-\(UUID().uuidString.prefix(8))")
        do {
            try await makeDirectory(folder)
            try await write(probe, data: Data("ok".utf8))
            try await remove(probe)
            return true
        } catch {
            try? await remove(probe)
            return false
        }
    }

    /// Every file under `root`, depth first. Folders whose names start with "." or "@" are skipped
    /// (recycle bins, snapshots, the app's own history folders).
    /// A folder below the root that can't be read is passed to `unreadable` and skipped; only the root itself
    /// failing stops the walk. Folders named in `skipping` (paths from the root) are left out entirely.
    func walk(_ root: String, maxDepth: Int = 8, skipping: Set<String> = [], unreadable: ((String, ShareError) -> Void)? = nil,
              visit: (ShareEntry) async throws -> Void) async throws {
        let skip = Set(skipping.map { SharePath.normalize($0).lowercased() })
        var stack: [(String, Int)] = [(root, 0)]
        while let (dir, depth) = stack.popLast() {
            try Task.checkCancellation()
            let entries: [ShareEntry]
            do {
                entries = try await list(dir).sorted { $0.path < $1.path }
            } catch let error as ShareError where dir != root {
                // A share that has gone away stops the scan; one folder that refuses doesn't.
                if error.isConnectivity || error == .cancelled { throw error }
                unreadable?(dir, error)
                continue
            }
            for entry in entries {
                let name = entry.name
                if name.hasPrefix(".") || name.hasPrefix("@") || name.hasPrefix("$") || name.hasPrefix("#") { continue }
                if entry.isDirectory {
                    if skip.contains(SharePath.normalize(entry.path).lowercased()) { continue }
                    if depth < maxDepth { stack.append((entry.path, depth + 1)) }
                } else {
                    try await visit(entry)
                }
            }
        }
    }
}

public enum SharePath {
    public static func normalize(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: true)
            .filter { $0 != "." }
            .joined(separator: "/")
    }

    public static func join(_ a: String, _ b: String) -> String {
        normalize(a + "/" + b)
    }

    public static func parent(_ path: String) -> String {
        var parts = normalize(path).split(separator: "/")
        if !parts.isEmpty { parts.removeLast() }
        return parts.joined(separator: "/")
    }

    public static func name(_ path: String) -> String {
        normalize(path).split(separator: "/").last.map(String.init) ?? ""
    }

    public static func ext(_ path: String) -> String {
        let n = name(path)
        guard let dot = n.lastIndex(of: "."), dot != n.startIndex else { return "" }
        return n[n.index(after: dot)...].lowercased()
    }

    public static func stem(_ path: String) -> String {
        let n = name(path)
        guard let dot = n.lastIndex(of: "."), dot != n.startIndex else { return n }
        return String(n[..<dot])
    }

    /// True when a path tries to climb out of its root.
    public static func escapes(_ path: String) -> Bool {
        path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").contains("..")
    }
}
