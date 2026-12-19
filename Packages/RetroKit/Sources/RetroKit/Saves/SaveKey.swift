import Foundation

/// One file the vault looks after: a battery save, a memory card, a save state, its thumbnail, or settings.
public struct SaveKey: Hashable, Codable, Sendable {
    /// Folder under the vault root, e.g. "saves/snes/moss-temple-1a2b3c4d".
    public var folder: String
    /// File name inside it, e.g. "battery.srm" or "slot1.state".
    public var name: String

    public init(folder: String, name: String) {
        self.folder = SharePath.normalize(folder)
        self.name = name
    }

    public var path: String { SharePath.join(folder, name) }
    var id: String { stableID(path) }
}

/// What a copy on the share looked like when the vault last agreed with it.
public struct RemoteStamp: Codable, Hashable, Sendable {
    public var size: Int64
    public var modifiedMs: Int64

    init(_ entry: ShareEntry) {
        size = entry.size
        modifiedMs = Int64(((entry.modified?.timeIntervalSince1970) ?? 0) * 1000)
    }
}

struct PendingRecord: Codable, Sendable {
    var key: SaveKey
    var modified: Date
    var base: RemoteStamp?
    /// Set when the share's copy turned out to be newer: this one is kept only as an older version.
    var historyOnly = false
    var attempts = 0
}

/// A few hundred kilobytes that survive when tvOS wipes the app's local files. The app backs it with its
/// preferences; the vault uses it for small saves that could not reach the share before the app closed.
public protocol EmergencyStore: Sendable {
    func load() -> Data?
    func save(_ data: Data?)
}

public final class MemoryEmergencyStore: EmergencyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    public init() {}
    public func load() -> Data? { lock.withLock { data } }
    public func save(_ data: Data?) { lock.withLock { self.data = data } }
}
