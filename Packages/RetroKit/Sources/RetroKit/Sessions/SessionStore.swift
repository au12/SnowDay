import Foundation

/// What to do with a game's local copy when the game is quit.
public enum KeepPolicy: Codable, Equatable, Sendable {
    /// "Delete games when I quit" (the default).
    case deleteOnQuit
    /// "Keep recent games, up to N GB".
    case keepRecent(maxBytes: Int64)
}

/// Looks after the temporary copies of disc games on the Apple TV.
///
/// Every running game has a session folder inside Caches. Quitting deletes it; pressing Home keeps it for
/// half an hour so the game can be resumed; and every launch starts by deleting whatever is left, because
/// tvOS often ends the app without telling it.
public final class SessionStore: @unchecked Sendable {
    public struct Session: Codable, Equatable, Sendable {
        public var id: String
        public var gameID: String
        public var folder: URL
        public var started: Date
        public var suspended: Date?
    }

    public enum SpaceError: Error, Equatable {
        /// Not enough room, even after clearing kept games. Sizes in bytes.
        case notEnough(needed: Int64, free: Int64)
    }

    public static let resumeWindow: TimeInterval = 30 * 60
    /// Room always left free so tvOS and the save states have somewhere to go.
    public static let headroom: Int64 = 512 << 20

    private let root: URL
    private let fm = FileManager.default
    private let now: @Sendable () -> Date
    private let lock = NSLock()

    public var sessionsDir: URL { root.appendingPathComponent("Sessions") }
    public var keptDir: URL { root.appendingPathComponent("KeptGames") }

    public init(caches: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.root = caches.appendingPathComponent("Games")
        self.now = now
    }

    /// Call first thing at launch. Returns how many leftover session folders were removed.
    @discardableResult
    public func cleanUpAtLaunch(policy: KeepPolicy) -> Int {
        let leftovers = (try? fm.contentsOfDirectory(atPath: sessionsDir.path)) ?? []
        for name in leftovers { try? fm.removeItem(at: sessionsDir.appendingPathComponent(name)) }
        try? fm.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        switch policy {
        case .deleteOnQuit: try? fm.removeItem(at: keptDir)
        case .keepRecent(let maxBytes): trimKept(to: maxBytes)
        }
        return leftovers.count
    }

    public func begin(gameID: String) throws -> Session {
        let id = UUID().uuidString
        let folder = sessionsDir.appendingPathComponent(id)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let session = Session(id: id, gameID: gameID, folder: folder, started: now(), suspended: nil)
        write(session)
        return session
    }

    private func write(_ session: Session) {
        try? JSONEncoder().encode(session).write(to: session.folder.appendingPathComponent("session.json"), options: .atomic)
    }

    /// Home was pressed: keep the folder and note the time.
    public func suspend(_ session: inout Session) {
        session.suspended = now()
        write(session)
    }

    /// Back in the foreground. True means the session is still good; false means it sat too long and has been
    /// deleted, so the game must be reopened from its saved state with a fresh copy.
    public func resume(_ session: inout Session) -> Bool {
        guard let since = session.suspended else { return fm.fileExists(atPath: session.folder.path) }
        if now().timeIntervalSince(since) > SessionStore.resumeWindow || !fm.fileExists(atPath: session.folder.path) {
            try? fm.removeItem(at: session.folder)
            return false
        }
        session.suspended = nil
        write(session)
        return true
    }

    /// The game was quit. Deletes the folder, or files its disc images under kept games first.
    public func end(_ session: Session, policy: KeepPolicy, keeping files: [URL] = []) {
        if case .keepRecent(let maxBytes) = policy, !files.isEmpty {
            let dest = keptDir.appendingPathComponent(session.gameID)
            try? fm.removeItem(at: dest)
            try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
            for file in files where file.path.hasPrefix(session.folder.path) {
                try? fm.moveItem(at: file, to: dest.appendingPathComponent(file.lastPathComponent))
            }
            touchKept(session.gameID)
            trimKept(to: maxBytes)
        }
        try? fm.removeItem(at: session.folder)
    }

    /// A kept copy of a game's file, if there is one of the right size.
    public func kept(gameID: String, name: String, size: Int64) -> URL? {
        let url = keptDir.appendingPathComponent(gameID).appendingPathComponent(name)
        guard let attrs = try? fm.attributesOfItem(atPath: url.path), (attrs[.size] as? NSNumber)?.int64Value == size else { return nil }
        touchKept(gameID)
        return url
    }

    private func touchKept(_ gameID: String) {
        try? fm.setAttributes([.modificationDate: now()], ofItemAtPath: keptDir.appendingPathComponent(gameID).path)
    }

    public func keptBytes() -> Int64 { size(of: keptDir) }

    private func size(of dir: URL) -> Int64 {
        guard let walker = fm.enumerator(at: dir, includingPropertiesForKeys: nil) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            if let attrs = try? fm.attributesOfItem(atPath: url.path), (attrs[.type] as? FileAttributeType) == .typeRegular {
                total += (attrs[.size] as? NSNumber)?.int64Value ?? 0
            }
        }
        return total
    }

    /// Deletes the least recently played kept games until what remains fits.
    public func trimKept(to maxBytes: Int64) {
        lock.lock(); defer { lock.unlock() }
        let names = (try? fm.contentsOfDirectory(atPath: keptDir.path)) ?? []
        var folders = names.map { name -> (URL, Date, Int64) in
            let url = keptDir.appendingPathComponent(name)
            let date = ((try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date) ?? .distantPast
            return (url, date, size(of: url))
        }.sorted { $0.1 > $1.1 }
        var total = folders.reduce(0) { $0 + $1.2 }
        while total > maxBytes, let oldest = folders.popLast() {
            try? fm.removeItem(at: oldest.0)
            total -= oldest.2
        }
    }

    public func freeBytes() -> Int64 {
        let attrs = try? fm.attributesOfFileSystem(forPath: root.deletingLastPathComponent().path)
        return (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
    }

    /// Makes sure `bytes` fit, clearing kept games if that is what it takes.
    public func ensureRoom(for bytes: Int64, free: Int64? = nil) throws {
        var available = free ?? freeBytes()
        let needed = bytes + SessionStore.headroom
        if available >= needed { return }
        let kept = keptBytes()
        if kept > 0 {
            trimKept(to: max(0, kept - (needed - available)))
            available = free.map { $0 + (kept - keptBytes()) } ?? freeBytes()
        }
        if available < needed { throw SpaceError.notEnough(needed: needed, free: available) }
    }
}
