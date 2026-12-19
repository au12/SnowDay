// Snow Day: small services the app model leans on.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Security
import Network
import RetroKit

enum AppInfo {
    static let name = "Snow Day"
    /// Folder on the share that holds saves, settings, the library index, logs and reports.
    static let shareFolder = "Snow Day"
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0" }
    static var device: String {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var machine = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.machine", &machine, &size, nil, 0)
        return String(cString: machine)
    }
    static var system: String { "tvOS " + ProcessInfo.processInfo.operatingSystemVersionString }
}

/// The SMB password lives here and nowhere else on disk.
enum Keychain {
    private static let service = "com.au12.snowday.share"
    /// For this run only, in case the Keychain refuses a write (an unsigned simulator build does). Never written out.
    private static var session: [String: String] = [:]
    private static let lock = NSLock()

    static func set(_ password: String?, account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        lock.withLock { session[account] = (password?.isEmpty ?? true) ? nil : password }
        guard let password, !password.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(password.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess { log("The Keychain didn't keep the password (status \(status)); it is remembered until Snow Day quits.") }
    }

    static func get(account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else {
            return lock.withLock { session[account] }
        }
        return String(data: data, encoding: .utf8)
    }
}

/// Everything small enough to live in preferences, which tvOS keeps when it clears the rest.
struct Settings: Codable, Equatable {
    var games: ShareAddress?
    /// Where saves go when the games share is read-only. Nil means "the same place as the games".
    var saves: ShareAddress?
    var keep: KeepPolicy = .deleteOnQuit
    var filter: PictureFilter = .sharp
    /// On by default while the app is a speed test (0.x). Turn the default off for 1.0.
    var showSpeed = true
    var preferredCore: [String: String] = [:]       // console → core id
    var preferredRenderer: [String: String] = [:]   // core id → renderer id
    var buttonMaps: [String: ButtonMap] = [:]        // console → remapped buttons
    /// Run-ahead frames for the 2D consoles when a game has no choice of its own. 0 is off.
    var runAhead = 0

    init() {}

    // Settings saved by an older build lack the newer keys; each one falls back to its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        games = try c.decodeIfPresent(ShareAddress.self, forKey: .games)
        saves = try c.decodeIfPresent(ShareAddress.self, forKey: .saves)
        keep = try c.decodeIfPresent(KeepPolicy.self, forKey: .keep) ?? .deleteOnQuit
        filter = try c.decodeIfPresent(PictureFilter.self, forKey: .filter) ?? .sharp
        showSpeed = try c.decodeIfPresent(Bool.self, forKey: .showSpeed) ?? true
        preferredCore = try c.decodeIfPresent([String: String].self, forKey: .preferredCore) ?? [:]
        preferredRenderer = try c.decodeIfPresent([String: String].self, forKey: .preferredRenderer) ?? [:]
        buttonMaps = try c.decodeIfPresent([String: ButtonMap].self, forKey: .buttonMaps) ?? [:]
        runAhead = try c.decodeIfPresent(Int.self, forKey: .runAhead) ?? 0
    }

    static let key = "settings.v1"

    static func load() -> Settings {
        guard let data = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Settings.key) }
    }
}

enum PictureFilter: String, Codable, CaseIterable, Identifiable {
    case sharp, crt, lcd, smooth
    var id: String { rawValue }
    var label: String {
        switch self {
        case .sharp: return "Sharp pixels"
        case .crt: return "CRT television"
        case .lcd: return "Handheld LCD"
        case .smooth: return "Smooth"
        }
    }
}

/// The few hundred kilobytes of preferences double as the vault's last-resort store for small saves.
final class DefaultsEmergencyStore: EmergencyStore, @unchecked Sendable {
    private let key = "emergency.saves.v1"
    func load() -> Data? { UserDefaults.standard.data(forKey: key) }
    func save(_ data: Data?) {
        if let data { UserDefaults.standard.set(data, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }
}

/// Finds file servers that announce themselves on the home network.
final class ServerBrowser: ObservableObject {
    struct Server: Identifiable, Hashable {
        var name: String
        var host: String
        var id: String { host }
    }

    @Published var servers: [Server] = []
    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: "_smb._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap { result -> Server? in
                guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                // Bonjour names resolve as "<name>.local" on a home network.
                let host = name.replacingOccurrences(of: " ", with: "-") + ".local"
                return Server(name: name, host: host)
            }
            DispatchQueue.main.async { self?.servers = found.sorted { $0.name.lowercased() < $1.name.lowercased() } }
        }
        b.start(queue: .main)
        browser = b
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }
}

/// Lines worth keeping, held in memory and written to the share so one file can be sent back.
final class AppLog: @unchecked Sendable {
    static let shared = AppLog()
    private let lock = NSLock()
    private var lines: [String] = []
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    func add(_ text: String) {
        let line = "\(formatter.string(from: Date())) \(text)"
        lock.lock()
        lines.append(line)
        if lines.count > 4000 { lines.removeFirst(lines.count - 4000) }
        lock.unlock()
        #if DEBUG
        NSLog("%@", line)
        #endif
    }

    func text() -> String {
        lock.lock(); defer { lock.unlock() }
        return "\(AppInfo.name) \(AppInfo.version) (\(AppInfo.build)), \(AppInfo.device), \(AppInfo.system)\n" + lines.joined(separator: "\n") + "\n"
    }
}

func log(_ text: String) { AppLog.shared.add(text) }

/// Memory the app is using, as tvOS counts it against the limit.
func memoryFootprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
}

func thermalName(_ state: ProcessInfo.ThermalState) -> String {
    switch state {
    case .nominal: return "nominal"
    case .fair: return "fair"
    case .serious: return "serious"
    case .critical: return "critical"
    @unknown default: return "unknown"
    }
}
