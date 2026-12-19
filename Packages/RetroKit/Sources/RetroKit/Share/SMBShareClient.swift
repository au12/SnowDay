import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import AMSMB2

/// Where a share lives. The password is not part of this: it stays in the Keychain.
public struct ShareAddress: Codable, Hashable, Sendable {
    public var host: String
    public var port: Int?
    public var share: String
    /// Folder inside the share that this client treats as its root. Empty for the share itself.
    public var folder: String
    public var user: String?
    public var domain: String?

    public init(host: String, port: Int? = nil, share: String, folder: String = "", user: String? = nil, domain: String? = nil) {
        self.host = host
        self.port = port
        self.share = share
        self.folder = SharePath.normalize(folder)
        self.user = (user?.isEmpty ?? true) ? nil : user
        self.domain = (domain?.isEmpty ?? true) ? nil : domain
    }

    public var isGuest: Bool { user == nil }

    public var serverURL: URL? {
        var c = URLComponents()
        c.scheme = "smb"
        c.host = host
        c.port = port
        return c.url
    }

    /// "tower/games/roms" for the interface.
    public var displayName: String {
        SharePath.join(SharePath.join(host, share), folder)
    }

    /// Stable Keychain account name for this server and user.
    public var keychainAccount: String { "\(user ?? "guest")@\(host.lowercased())" }
}

/// SMB 2 and 3 through AMSMB2. Keeps a small pool of connections so several chunks of a big file can be
/// read at once, and replaces a connection that has dropped.
public final class SMBShareClient: ShareClient, @unchecked Sendable {
    public let address: ShareAddress
    private let pool: Pool

    public init(address: ShareAddress, password: String?, connections: Int = 4, timeout: TimeInterval = 20) {
        self.address = address
        self.pool = Pool(address: address, password: password, limit: max(1, connections), timeout: timeout)
    }

    /// Share names a server offers, for the setup screen.
    public static func shares(host: String, port: Int? = nil, user: String?, password: String?, domain: String? = nil,
                              timeout: TimeInterval = 10) async throws -> [String] {
        let address = ShareAddress(host: host, port: port, share: "IPC$", user: user, domain: domain)
        guard let manager = Pool.makeManager(address, password: password, timeout: timeout) else { throw ShareError.other("\"\(host)\" isn't a valid server name.") }
        do {
            let list = try await withDeadline(timeout * 2) { try await manager.listShares(enumerateHidden: false) }
            try? await manager.disconnectShare(gracefully: false)
            return list.map { $0.name }.filter { !$0.hasSuffix("$") }.sorted { $0.lowercased() < $1.lowercased() }
        } catch {
            let mapped = SMBShareClient.map(error, host)
            if !mapped.isConnectivity, !NetProbe.canConnect(host: host, port: port ?? 445, timeout: 2) { throw ShareError.connectionLost }
            throw mapped
        }
    }

    public func disconnect() async { await pool.closeAll() }

    private func full(_ path: String) throws -> String {
        if SharePath.escapes(path) { throw ShareError.accessDenied(path) }
        return "/" + SharePath.join(address.folder, path)
    }

    private func relative(_ name: String, in dir: String) -> String { SharePath.join(dir, name) }

    private static func entry(_ attrs: [URLResourceKey: Any], path: String) -> ShareEntry {
        let type = attrs[.fileResourceTypeKey] as? URLFileResourceType
        let isDir = (attrs[.isDirectoryKey] as? Bool) ?? (type == .directory)
        let size = (attrs[.fileSizeKey] as? Int64) ?? (attrs[.fileSizeKey] as? NSNumber)?.int64Value ?? 0
        return ShareEntry(path: SharePath.normalize(path), isDirectory: isDir, size: isDir ? 0 : size,
                          modified: attrs[.contentModificationDateKey] as? Date)
    }

    public func list(_ path: String) async throws -> [ShareEntry] {
        let remote = try full(path)
        return try await pool.run(path) { m in
            let items = try await m.contentsOfDirectory(atPath: remote, recursive: false)
            return items.compactMap { attrs -> ShareEntry? in
                guard let name = attrs[.nameKey] as? String, name != ".", name != ".." else { return nil }
                return SMBShareClient.entry(attrs, path: SharePath.join(path, name))
            }
        }
    }

    public func stat(_ path: String) async throws -> ShareEntry {
        let remote = try full(path)
        return try await pool.run(path) { m in
            let attrs = try await m.attributesOfItem(atPath: remote)
            return SMBShareClient.entry(attrs, path: path)
        }
    }

    public func read(_ path: String, offset: Int64, length: Int) async throws -> Data {
        let remote = try full(path)
        guard length > 0 else { return Data() }
        let range = UInt64(offset)..<(UInt64(offset) + UInt64(length))
        return try await pool.run(path, bytes: length) { m in
            try await m.contents(atPath: remote, range: range, progress: nil)
        }
    }

    public func write(_ path: String, data: Data) async throws {
        let remote = try full(path)
        try await pool.run(path, bytes: data.count) { m in
            try await m.write(data: data, toPath: remote, progress: nil)
        }
    }

    public func move(_ from: String, to: String) async throws {
        let a = try full(from), b = try full(to)
        do {
            try await pool.run(from, retry: false) { m in try await m.moveItem(atPath: a, toPath: b) }
        } catch let error as ShareError where error.isConnectivity {
            // The rename may have happened before the connection dropped. Look before failing.
            if let done = try? await exists(to), done, (try? await exists(from)) == false { return }
            throw error
        }
    }

    public func remove(_ path: String) async throws {
        let remote = try full(path)
        try await pool.run(path) { m in try await m.removeItem(atPath: remote) }
    }

    public func makeDirectory(_ path: String) async throws {
        if SharePath.escapes(path) { throw ShareError.accessDenied(path) }
        // The client's own root folder is created too, so a save location that doesn't exist yet just works.
        let clean = SharePath.join(address.folder, path)
        guard !clean.isEmpty else { return }
        var built = ""
        for part in clean.split(separator: "/") {
            built = SharePath.join(built, String(part))
            let remote = "/" + built
            let label = built
            do {
                try await pool.run(label) { m in try await m.createDirectory(atPath: remote) }
            } catch ShareError.alreadyExists {
                continue
            } catch {
                // Some servers answer "access denied" or a generic error for a folder that exists.
                let existing = try? await pool.run(label) { m in
                    SMBShareClient.entry(try await m.attributesOfItem(atPath: remote), path: label)
                }
                if existing?.isDirectory == true { continue }
                throw error
            }
        }
    }

    public func freeSpace() async throws -> Int64? {
        let remote = try full("")
        return try await pool.run("") { m in
            let attrs = try await m.attributesOfFileSystem(forPath: remote)
            return (attrs[.systemFreeSize] as? NSNumber)?.int64Value
        }
    }

    static func map(_ error: Error, _ path: String) -> ShareError {
        if let e = error as? ShareError { return e }
        if error is CancellationError { return .cancelled }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain {
            switch Int32(truncatingIfNeeded: ns.code) {
            case ENOENT, ENOTDIR: return .notFound(path)
            case EACCES, EPERM: return .accessDenied(path)
            #if canImport(Darwin)
            case EAUTH: return .accessDenied(path)
            #endif
            case EROFS: return .readOnly
            case ENOSPC, EDQUOT: return .diskFull
            case EEXIST, ENOTEMPTY: return .alreadyExists(path)
            case ETIMEDOUT: return .timedOut
            case ECANCELED: return .cancelled
            case ENOTCONN, ECONNRESET, ECONNABORTED, ECONNREFUSED, EPIPE, ENETDOWN, ENETUNREACH, EHOSTDOWN,
                 EHOSTUNREACH, ENETRESET, EIO, EBADF, ESHUTDOWN:
                return .connectionLost
            default: break
            }
        }
        return .other(ns.localizedDescription)
    }

    /// Hands out connected managers. A manager that hit a connection error is thrown away.
    actor Pool {
        private let address: ShareAddress
        private let password: String?
        private let limit: Int
        private let timeout: TimeInterval
        private var idle: [SMB2Manager] = []
        private var open = 0
        private var waiters: [CheckedContinuation<Void, Never>] = []

        init(address: ShareAddress, password: String?, limit: Int, timeout: TimeInterval) {
            self.address = address
            self.password = password
            self.limit = limit
            self.timeout = timeout
        }

        static func makeManager(_ address: ShareAddress, password: String?, timeout: TimeInterval) -> SMB2Manager? {
            guard let url = address.serverURL else { return nil }
            let credential = address.user.map { URLCredential(user: $0, password: password ?? "", persistence: .forSession) }
            guard let m = SMB2Manager(url: url, domain: address.domain ?? "", credential: credential) else { return nil }
            m.timeout = timeout
            return m
        }

        private func acquire() async throws -> SMB2Manager {
            while true {
                if let m = idle.popLast() { return m }
                if open < limit {
                    open += 1
                    do {
                        guard let m = Pool.makeManager(address, password: password, timeout: timeout) else {
                            throw ShareError.other("\"\(address.host)\" isn't a valid server name.")
                        }
                        let share = address.share
                        try await withDeadline(timeout * 2) { try await m.connectShare(name: share, encrypted: false) }
                        return m
                    } catch {
                        open -= 1
                        wake()
                        var mapped = SMBShareClient.map(error, address.share)
                        if !mapped.isConnectivity, mapped != .cancelled, !reachable() { mapped = .connectionLost }
                        throw mapped
                    }
                }
                await withCheckedContinuation { waiters.append($0) }
            }
        }

        private func wake() {
            if !waiters.isEmpty { waiters.removeFirst().resume() }
        }

        private func release(_ m: SMB2Manager, healthy: Bool) {
            if healthy {
                idle.append(m)
            } else {
                open -= 1
                Task.detached { try? await m.disconnectShare(gracefully: false) }
            }
            wake()
        }

        func closeAll() {
            let all = idle
            idle = []
            open -= all.count
            for m in all { Task.detached { try? await m.disconnectShare(gracefully: false) } }
        }

        /// A deadline for one request: the client's timeout, plus time for the bytes a big read or write moves
        /// (reckoned at a slow 2 MB a second).
        private func deadline(bytes: Int) -> TimeInterval { timeout * 2 + Double(bytes) / 2_000_000 }

        func run<T: Sendable>(_ label: String, retry: Bool = true, bytes: Int = 0,
                              _ body: @escaping @Sendable (SMB2Manager) async throws -> T) async throws -> T {
            var attempt = 0
            while true {
                attempt += 1
                try Task.checkCancellation()
                let m = try await acquire()
                do {
                    let value = try await withDeadline(deadline(bytes: bytes)) { try await body(m) }
                    release(m, healthy: true)
                    return value
                } catch {
                    var mapped = SMBShareClient.map(error, label)
                    if mapped == .cancelled { release(m, healthy: false); throw mapped }
                    if !mapped.isConnectivity, Pool.isVague(error), !reachable() { mapped = .connectionLost }
                    release(m, healthy: !mapped.isConnectivity)
                    // One fresh connection gets one more try: the old one may simply have idled out.
                    if mapped.isConnectivity, retry, attempt == 1 { continue }
                    throw mapped
                }
            }
        }

        /// libsmb2 answers "operation not permitted" both for a refusal and for a connection that failed.
        static func isVague(_ error: Error) -> Bool {
            let ns = error as NSError
            return ns.domain == NSPOSIXErrorDomain && (ns.code == Int(EPERM) || ns.code == Int(EACCES) || ns.code == Int(EINVAL))
        }

        nonisolated func reachable() -> Bool {
            NetProbe.canConnect(host: address.host, port: address.port ?? 445, timeout: 2)
        }
    }
}
