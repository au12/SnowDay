import Foundation

/// Keeps every save on the share, because tvOS may wipe whatever the app stores on the Apple TV.
///
/// The share holds the real copy. A change is written to local storage at once, copied to the share a
/// few seconds later (and again on pause, Home and quit), and stays queued while the server is away.
/// A copy goes up under a temporary name and is renamed into place, so a dropped connection can't leave
/// half a save where a whole one was. The previous copies are kept as versions.
public actor SaveVault {
    public struct Status: Sendable, Equatable {
        public var pending = 0
        /// Save folders with something that hasn't reached the share yet ("not backed up yet").
        public var pendingFolders: Set<String> = []
        public var lastError: ShareError?
        public var lastBackup: Date?
        public var online = false
        public init() {}
    }

    public enum Source: Sendable, Equatable {
        case share              // the share's copy
        case waitingCopy        // a newer local copy that hasn't been backed up yet
        case lastKnownCopy      // the server is away: the copy this Apple TV last saw
    }

    public struct Restored: Sendable {
        public var data: Data
        public var source: Source
        public var modified: Date?
    }

    public struct Version: Sendable, Equatable {
        public var path: String
        public var date: Date
        public var size: Int64
        /// A copy that lost a conflict and was kept instead of thrown away.
        public var isConflict: Bool
    }

    public enum VaultError: Error, Equatable {
        /// The server can't be reached and this Apple TV holds no copy, so nobody knows whether a save exists.
        case unknownWhileOffline
    }

    private var share: ShareClient?
    private let root: String
    private let local: URL
    private let maxVersions: Int
    private let debounce: TimeInterval
    private let emergency: EmergencyStore?
    private let now: @Sendable () -> Date

    private var pending: [String: PendingRecord] = [:]
    private var synced: [String: RemoteStamp] = [:]
    private var repaired: Set<String> = []
    private var timer: Task<Void, Never>?
    private var uploading = false
    private var retryDelay: TimeInterval = 15
    private var state = Status()
    private var listeners: [UUID: AsyncStream<Status>.Continuation] = [:]

    static let historyFolder = ".history"
    static let partMarker = ".part-"
    static let verifyLimit: Int64 = 8 << 20
    static let emergencyItemLimit = 160 << 10
    static let emergencyBudget = 300 << 10

    public init(root: String, local: URL, maxVersions: Int = 5, debounce: TimeInterval = 3,
                emergency: EmergencyStore? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.root = SharePath.normalize(root)
        self.local = local
        self.maxVersions = max(1, maxVersions)
        self.debounce = debounce
        self.emergency = emergency
        self.now = now
        let fm = FileManager.default
        try? fm.createDirectory(at: local.appendingPathComponent("pending"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: local.appendingPathComponent("mirror"), withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: local.appendingPathComponent("synced.json")),
           let map = try? JSONDecoder().decode([String: RemoteStamp].self, from: data) {
            synced = map
        }
        let dir = local.appendingPathComponent("pending")
        for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasSuffix(".json") {
            let url = dir.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url), let record = try? JSONDecoder().decode(PendingRecord.self, from: data),
                  fm.fileExists(atPath: url.deletingPathExtension().appendingPathExtension("bin").path) else { continue }
            pending[record.key.id] = record
        }
        // Local files may have been wiped while the app was closed. The emergency store may still hold them.
        if let blob = emergency?.load(), let items = try? JSONDecoder().decode([EmergencyItem].self, from: blob) {
            for item in items where pending[item.record.key.id] == nil {
                let id = item.record.key.id
                try? item.data.write(to: dir.appendingPathComponent(id + ".bin"), options: .atomic)
                try? JSONEncoder().encode(item.record).write(to: dir.appendingPathComponent(id + ".json"), options: .atomic)
                pending[id] = item.record
            }
        }
        state.pending = pending.count
        state.pendingFolders = Set(pending.values.map { $0.key.folder })
    }

    // MARK: Share

    /// Give the vault a server, or take it away with nil. Anything queued goes up straight away.
    public func attach(_ share: ShareClient?) {
        self.share = share
        repaired = []
        state.online = share != nil
        publish()
        if share != nil, !pending.isEmpty { schedule(after: 0) }
    }

    public func status() -> Status { state }

    public func updates() -> AsyncStream<Status> {
        let id = UUID()
        return AsyncStream { continuation in
            listeners[id] = continuation
            continuation.yield(state)
            continuation.onTermination = { [weak self] _ in Task { await self?.dropListener(id) } }
        }
    }

    private func dropListener(_ id: UUID) { listeners[id] = nil }

    private func publish() {
        state.pending = pending.count
        state.pendingFolders = Set(pending.values.map { $0.key.folder })
        for l in listeners.values { l.yield(state) }
    }

    // MARK: Saving

    /// Call whenever a save changes. Returns once the bytes are safe on local storage.
    public func record(_ key: SaveKey, data: Data, at date: Date? = nil) {
        let id = key.id
        let dir = local.appendingPathComponent("pending")
        var record = PendingRecord(key: key, modified: date ?? now(), base: synced[key.path])
        record.attempts = 0
        try? data.write(to: dir.appendingPathComponent(id + ".bin"), options: .atomic)
        try? JSONEncoder().encode(record).write(to: dir.appendingPathComponent(id + ".json"), options: .atomic)
        try? data.write(to: mirrorURL(key), options: .atomic)
        pending[id] = record
        publish()
        schedule(after: debounce)
    }

    /// Push everything now. Called on pause, on Home and on quit.
    @discardableResult
    public func flush() async -> Status {
        timer?.cancel()
        timer = nil
        await uploadAll()
        spillToEmergency()
        return state
    }

    private func schedule(after delay: TimeInterval) {
        timer?.cancel()
        timer = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            if Task.isCancelled { return }
            await self?.uploadAll()
        }
    }

    private func pendingData(_ id: String) -> Data? {
        try? Data(contentsOf: local.appendingPathComponent("pending").appendingPathComponent(id + ".bin"))
    }

    private func dropPending(_ id: String) {
        let dir = local.appendingPathComponent("pending")
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(id + ".bin"))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(id + ".json"))
        pending[id] = nil
    }

    private func persist(_ record: PendingRecord) {
        let dir = local.appendingPathComponent("pending")
        try? JSONEncoder().encode(record).write(to: dir.appendingPathComponent(record.key.id + ".json"), options: .atomic)
    }

    private func mirrorURL(_ key: SaveKey) -> URL {
        local.appendingPathComponent("mirror").appendingPathComponent(key.id + ".bin")
    }

    private func saveSynced() {
        try? JSONEncoder().encode(synced).write(to: local.appendingPathComponent("synced.json"), options: .atomic)
    }

    private func uploadAll() async {
        if uploading { return }
        guard let share else {
            state.online = false
            publish()
            return
        }
        uploading = true
        defer { uploading = false }
        var failure: ShareError?
        while failure == nil {
            guard let record = pending.values.sorted(by: { $0.modified < $1.modified }).first(where: { $0.attempts >= 0 }) else { break }
            let id = record.key.id
            guard let data = pendingData(id) else { dropPending(id); continue }
            do {
                try await upload(record, data: data, to: share)
                // A newer change may have arrived while this one was going up. Keep that one queued.
                if let current = pending[id] {
                    if current.modified == record.modified, current.historyOnly == record.historyOnly {
                        dropPending(id)
                    } else if !record.historyOnly, var newer = pending[id] {
                        // That newer change was made on top of the copy that just went up.
                        newer.base = synced[record.key.path]
                        pending[id] = newer
                        persist(newer)
                    }
                }
                state.lastBackup = now()
                state.lastError = nil
                state.online = true
                retryDelay = 15
                publish()
            } catch {
                let mapped = (error as? ShareError) ?? .other(String(describing: error))
                failure = mapped
                if var current = pending[id] {
                    current.attempts += 1
                    pending[id] = current
                    persist(current)
                }
            }
        }
        saveSynced()
        if let failure {
            state.lastError = failure
            if failure.isConnectivity { state.online = false }
            publish()
            // Try again later without being asked. A full or read-only share is retried slowly.
            let delay = failure.isConnectivity ? retryDelay : 120
            retryDelay = min(retryDelay * 2, 300)
            schedule(after: delay)
        } else {
            if pending.isEmpty { emergency?.save(nil) }
            publish()
        }
    }

    private func upload(_ record: PendingRecord, data: Data, to share: ShareClient) async throws {
        let key = record.key
        let path = SharePath.join(root, key.path)
        try await repairIfNeeded(key.folder, on: share)
        if record.historyOnly {
            try await putVersion(key, data: data, date: record.modified, conflict: true, on: share)
            return
        }
        if let live = try await share.statIfPresent(path) {
            let stamp = RemoteStamp(live)
            if stamp != record.base {
                // The share's copy isn't the one this change was made from.
                if live.size == Int64(data.count), live.size <= SaveVault.verifyLimit,
                   CRC32.checksum(try await share.readAll(path)) == CRC32.checksum(data) {
                    synced[key.path] = stamp
                    return
                }
                if let remoteDate = live.modified, remoteDate > record.modified {
                    // The share's copy is newer. It stays; ours is kept as a version.
                    try await putVersion(key, data: data, date: record.modified, conflict: true, on: share)
                    return
                }
                // Ours is newer. The share's copy becomes a version in the normal way below.
            }
        }
        try await put(key, data: data, on: share)
        synced[key.path] = RemoteStamp(try await share.stat(path))
    }

    // MARK: Share writes

    private static func partName(_ name: String, _ data: Data) -> String {
        "\(name)\(partMarker)\(data.count)-\(CRC32.hex(CRC32.checksum(data)))-\(UUID().uuidString.prefix(8))"
    }

    /// (base name, size, crc) from "battery.srm.part-8192-1A2B3C4D-abcdef12".
    static func parsePart(_ name: String) -> (String, Int64, UInt32)? {
        guard let range = name.range(of: partMarker, options: .backwards) else { return nil }
        let fields = name[range.upperBound...].split(separator: "-")
        guard fields.count == 3, let size = Int64(fields[0]), let crc = UInt32(fields[1], radix: 16) else { return nil }
        return (String(name[..<range.lowerBound]), size, crc)
    }

    private func writeChecked(_ path: String, data: Data, on share: ShareClient) async throws {
        do {
            try await share.write(path, data: data)
            let written = try await share.stat(path)
            guard written.size == Int64(data.count) else { throw ShareError.sizeMismatch(expected: Int64(data.count), actual: written.size) }
            if written.size <= SaveVault.verifyLimit {
                guard CRC32.checksum(try await share.readAll(path)) == CRC32.checksum(data) else { throw ShareError.other("The copy on the share doesn't match what was sent.") }
            }
        } catch {
            try? await share.remove(path)
            throw error
        }
    }

    private func put(_ key: SaveKey, data: Data, on share: ShareClient) async throws {
        let folder = SharePath.join(root, key.folder)
        let live = SharePath.join(folder, key.name)
        try await share.makeDirectory(folder)
        let part = SharePath.join(folder, SaveVault.partName(key.name, data))
        try await writeChecked(part, data: data, on: share)
        if let old = try await share.statIfPresent(live) {
            let history = SharePath.join(folder, SaveVault.historyFolder)
            try await share.makeDirectory(history)
            let ms = Int64(((old.modified ?? now()).timeIntervalSince1970) * 1000)
            try await moveUnique(live, toBase: SharePath.join(history, "\(key.name).\(ms)"), on: share)
        }
        try await share.move(part, to: live)
        try? await prune(key, on: share)
    }

    private func putVersion(_ key: SaveKey, data: Data, date: Date, conflict: Bool, on share: ShareClient) async throws {
        let history = SharePath.join(SharePath.join(root, key.folder), SaveVault.historyFolder)
        try await share.makeDirectory(history)
        let ms = Int64(date.timeIntervalSince1970 * 1000)
        let part = SharePath.join(history, SaveVault.partName("\(key.name).\(ms)", data))
        try await writeChecked(part, data: data, on: share)
        try await moveUnique(part, toBase: SharePath.join(history, "\(key.name).\(ms)") + (conflict ? ".conflict" : ""), on: share)
        try? await prune(key, on: share)
    }

    private func moveUnique(_ from: String, toBase base: String, on share: ShareClient) async throws {
        var target = base
        var n = 1
        while true {
            do { try await share.move(from, to: target); return } catch ShareError.alreadyExists {
                n += 1
                if n > 50 { throw ShareError.alreadyExists(base) }
                target = base.hasSuffix(".conflict") ? String(base.dropLast(9)) + "-\(n).conflict" : base + "-\(n)"
            }
        }
    }

    private static func parseVersion(_ entry: ShareEntry, name: String) -> Version? {
        let file = entry.name
        guard file.hasPrefix(name + "."), !file.contains(partMarker) else { return nil }
        var rest = String(file.dropFirst(name.count + 1))
        let conflict = rest.hasSuffix(".conflict")
        if conflict { rest = String(rest.dropLast(9)) }
        guard let ms = Int64(rest.split(separator: "-").first ?? "") else { return nil }
        return Version(path: entry.path, date: Date(timeIntervalSince1970: Double(ms) / 1000), size: entry.size, isConflict: conflict)
    }

    private func prune(_ key: SaveKey, on share: ShareClient) async throws {
        let history = SharePath.join(SharePath.join(root, key.folder), SaveVault.historyFolder)
        let versions = try await share.listIfPresent(history).compactMap { SaveVault.parseVersion($0, name: key.name) }
            .sorted { $0.date > $1.date }
        for old in versions.dropFirst(maxVersions - 1) { try? await share.remove(old.path) }
    }

    /// Finishes whatever an interrupted write left behind in one save folder.
    private func repairIfNeeded(_ folder: String, on share: ShareClient) async throws {
        if repaired.contains(folder) { return }
        let dir = SharePath.join(root, folder)
        let entries = try await share.listIfPresent(dir)
        var live = Set(entries.filter { !$0.isDirectory && !$0.name.contains(SaveVault.partMarker) }.map { $0.name })
        for entry in entries where !entry.isDirectory {
            guard let (base, size, crc) = SaveVault.parsePart(entry.name) else { continue }
            var promote = false
            if !live.contains(base), entry.size == size, size <= 256 << 20 {
                promote = CRC32.checksum(try await share.readAll(entry.path)) == crc
            }
            if promote {
                try await share.move(entry.path, to: SharePath.join(dir, base))
                live.insert(base)
            } else {
                try? await share.remove(entry.path)
            }
        }
        // A save with versions but no live copy: the rename into place never happened and the upload was lost.
        let history = SharePath.join(dir, SaveVault.historyFolder)
        var newest: [String: ShareEntry] = [:]
        for entry in try await share.listIfPresent(history) where !entry.isDirectory {
            if entry.name.contains(SaveVault.partMarker) { try? await share.remove(entry.path); continue }
            if entry.name.hasSuffix(".conflict") { continue }
            guard let dot = entry.name.lastIndex(of: "."), Int64(entry.name[entry.name.index(after: dot)...].split(separator: "-").first ?? "") != nil else { continue }
            let base = String(entry.name[..<dot])
            if live.contains(base) { continue }
            if let seen = newest[base], seen.name >= entry.name { continue }
            newest[base] = entry
        }
        for (base, entry) in newest {
            let data = try await share.readAll(entry.path)
            let part = SharePath.join(dir, SaveVault.partName(base, data))
            try await writeChecked(part, data: data, on: share)
            try await share.move(part, to: SharePath.join(dir, base))
        }
        repaired.insert(folder)
    }

    // MARK: Loading

    /// The newest copy of a save, wherever it is. Nil when there has never been one.
    public func restore(_ key: SaveKey) async throws -> Restored? {
        let id = key.id
        let waiting: (PendingRecord, Data)? = {
            guard let record = pending[id], !record.historyOnly, let data = pendingData(id) else { return nil }
            return (record, data)
        }()
        let mirror = try? Data(contentsOf: mirrorURL(key))

        func offline() throws -> Restored? {
            if let (record, data) = waiting { return Restored(data: data, source: .waitingCopy, modified: record.modified) }
            if let mirror { return Restored(data: mirror, source: .lastKnownCopy, modified: nil) }
            throw VaultError.unknownWhileOffline
        }
        guard let share else { return try offline() }
        do {
            try await repairIfNeeded(key.folder, on: share)
            let path = SharePath.join(root, key.path)
            let live = try await share.statIfPresent(path)
            if let (record, data) = waiting {
                if let live, let remoteDate = live.modified, remoteDate > record.modified, RemoteStamp(live) != record.base {
                    // Someone saved to the share after this local change. Theirs wins; ours becomes a version.
                    var demoted = record
                    demoted.historyOnly = true
                    pending[id] = demoted
                    persist(demoted)
                    schedule(after: 0)
                } else {
                    return Restored(data: data, source: .waitingCopy, modified: record.modified)
                }
            }
            guard let live else { return nil }
            let data = try await share.readAll(path)
            try? data.write(to: mirrorURL(key), options: .atomic)
            synced[key.path] = RemoteStamp(live)
            saveSynced()
            state.online = true
            return Restored(data: data, source: .share, modified: live.modified)
        } catch let error as ShareError where error.isConnectivity {
            state.online = false
            state.lastError = error
            publish()
            return try offline()
        }
    }

    /// Older copies of one save, newest first.
    public func versions(of key: SaveKey) async throws -> [Version] {
        guard let share else { return [] }
        let history = SharePath.join(SharePath.join(root, key.folder), SaveVault.historyFolder)
        return try await share.listIfPresent(history).compactMap { SaveVault.parseVersion($0, name: key.name) }
            .sorted { $0.date > $1.date }
    }

    public func data(of version: Version) async throws -> Data {
        guard let share else { throw ShareError.connectionLost }
        return try await share.readAll(version.path)
    }

    /// Removes a save. The share's copy is kept as a version, so this can be undone until it ages out.
    public func remove(_ key: SaveKey) async throws {
        dropPending(key.id)
        try? FileManager.default.removeItem(at: mirrorURL(key))
        synced[key.path] = nil
        saveSynced()
        publish()
        guard let share else { return }
        let folder = SharePath.join(root, key.folder)
        let live = SharePath.join(folder, key.name)
        guard let old = try await share.statIfPresent(live) else { return }
        let history = SharePath.join(folder, SaveVault.historyFolder)
        try await share.makeDirectory(history)
        let ms = Int64(((old.modified ?? now()).timeIntervalSince1970) * 1000)
        try await moveUnique(live, toBase: SharePath.join(history, "\(key.name).\(ms)"), on: share)
        try? await prune(key, on: share)
    }

    /// File names with a live copy in one save folder (for listing save states).
    public func names(in folder: String) async -> [String] {
        var names = Set(pending.values.filter { $0.key.folder == SharePath.normalize(folder) && !$0.historyOnly }.map { $0.key.name })
        if let share, let entries = try? await share.listIfPresent(SharePath.join(root, folder)) {
            for e in entries where !e.isDirectory && !e.name.contains(SaveVault.partMarker) { names.insert(e.name) }
        }
        return names.sorted()
    }

    public func isPending(folder: String) -> Bool {
        state.pendingFolders.contains(SharePath.normalize(folder))
    }

    // MARK: Emergency store

    private struct EmergencyItem: Codable {
        var record: PendingRecord
        var data: Data
    }

    /// Small saves that still couldn't reach the share go into the few hundred kilobytes tvOS won't wipe.
    private func spillToEmergency() {
        guard let emergency else { return }
        if pending.isEmpty { emergency.save(nil); return }
        var items: [EmergencyItem] = []
        var used = 0
        for record in pending.values.sorted(by: { $0.modified > $1.modified }) {
            guard let data = pendingData(record.key.id), data.count <= SaveVault.emergencyItemLimit,
                  used + data.count <= SaveVault.emergencyBudget else { continue }
            used += data.count
            items.append(EmergencyItem(record: record, data: data))
        }
        emergency.save(items.isEmpty ? nil : try? JSONEncoder().encode(items))
    }
}
