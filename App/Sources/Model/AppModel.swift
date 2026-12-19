// Snow Day: the app's state. Connects to the share, keeps the library, and starts games.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import SwiftUI
import RetroKit

@MainActor
final class AppModel: ObservableObject {
    enum Stage: Equatable { case starting, setup, home }

    @Published var stage: Stage = .starting
    @Published var settings = Settings.load()
    @Published var library = Library()
    @Published var saveStatus = SaveVault.Status()
    @Published var shareOnline = false
    @Published var scanning = false
    @Published var scanCount = 0
    @Published var notice: String?
    @Published var launch: LaunchState?
    @Published var playing: GameRunner?
    @Published var skipped: [String] = []

    let sessions: SessionStore
    let vault: SaveVault
    private(set) var games: ShareClient?
    private(set) var saves: ShareClient?
    private var launchTask: Task<Void, Never>?

    struct LaunchState: Equatable {
        var title: String
        var detail: String
        var fraction: Double
        var canCancel = true
    }

    init() {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        sessions = SessionStore(caches: caches)
        vault = SaveVault(root: AppInfo.shareFolder, local: caches.appendingPathComponent("Vault"), emergency: DefaultsEmergencyStore())
    }

    /// First thing at launch: clear whatever a previous run left behind, then connect.
    func start() async {
        let removed = sessions.cleanUpAtLaunch(policy: settings.keep)
        log("Launch. Removed \(removed) leftover session folder(s).")
        Task { for await status in await vault.updates() { self.saveStatus = status } }
        if let cached = try? Data(contentsOf: localIndex), let lib = try? Library.decode(cached) { library = lib }
        guard settings.games != nil else { stage = .setup; return }
        stage = .home
        await connect()
    }

    private var localIndex: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("library.json")
    }

    func client(for address: ShareAddress) -> ShareClient {
        SMBShareClient(address: address, password: Keychain.get(account: address.keychainAccount))
    }

    /// Opens the share, hands it to the vault and loads the library index from it.
    func connect() async {
        guard let address = settings.games else { return }
        let gamesClient = client(for: address)
        let savesClient = settings.saves.map { client(for: $0) } ?? gamesClient
        games = gamesClient
        saves = savesClient
        do {
            _ = try await gamesClient.list("")
            shareOnline = true
            await vault.attach(savesClient)
            if let restored = try? await vault.restore(Library.key), let lib = try? Library.decode(restored.data) {
                library = mergeLocalPlay(into: lib)
                try? restored.data.write(to: localIndex, options: .atomic)
            }
            if library.games.isEmpty { await rescan() }
        } catch {
            shareOnline = false
            let plain = (error as? ShareError)?.plainDescription ?? "\(error)"
            notice = "Can't reach \(address.displayName). \(plain)"
            log("Connect failed: \(plain)")
            await vault.attach(nil)
        }
    }

    /// Play times recorded since the index was last written to the share win over the share's copy.
    private func mergeLocalPlay(into remote: Library) -> Library {
        var merged = remote
        for (id, record) in library.records {
            if let theirs = merged.records[id], (theirs.lastPlayed ?? .distantPast) >= (record.lastPlayed ?? .distantPast) { continue }
            merged.records[id] = record
        }
        return merged
    }

    func saveLibrary() {
        guard let data = try? library.encoded() else { return }
        try? data.write(to: localIndex, options: .atomic)
        Task { await vault.record(Library.key, data: data) }
    }

    func rescan() async {
        guard let games, !scanning else { return }
        scanning = true
        scanCount = 0
        defer { scanning = false }
        do {
            let result = try await GameScanner().scan(games) { count in
                Task { @MainActor in self.scanCount = count }
            }
            library.apply(scan: result.games)
            skipped = result.skipped.map { "\($0.path): \($0.reason)" }
            log("Scan: \(result.filesSeen) files, \(result.games.count) games, \(result.skipped.count) skipped.")
            saveLibrary()
        } catch {
            notice = "The scan stopped. " + ((error as? ShareError)?.plainDescription ?? "\(error)")
        }
    }

    // MARK: Setup

    /// Saves a chosen server and folder. Returns a plain message when something is wrong.
    func finishSetup(games address: ShareAddress, password: String?) async -> String? {
        Keychain.set(password, account: address.keychainAccount)
        let candidate = client(for: address)
        do {
            _ = try await candidate.list("")
        } catch {
            return (error as? ShareError)?.plainDescription ?? "\(error)"
        }
        settings.games = address
        if await !candidate.canWrite(in: AppInfo.shareFolder) {
            // Keep going: the setup screen asks for a second place for saves.
            settings.save()
            return "read-only"
        }
        settings.saves = nil
        settings.save()
        stage = .home
        await connect()
        return nil
    }

    func setSaveLocation(_ address: ShareAddress, password: String?) async -> String? {
        Keychain.set(password, account: address.keychainAccount)
        let candidate = client(for: address)
        guard await candidate.canWrite(in: AppInfo.shareFolder) else { return "Snow Day can't write there either. Pick a share your user can change." }
        settings.saves = address
        settings.save()
        stage = .home
        await connect()
        return nil
    }

    func updateSettings(_ change: (inout Settings) -> Void) {
        change(&settings)
        settings.save()
    }

    // MARK: Playing

    func core(for game: GameFile) -> (CoreDescriptor, CoreDescriptor.Renderer)? {
        let choices = CoreCatalog.cores(for: game.console)
        let core = choices.first { $0.id == settings.preferredCore[game.console.rawValue] } ?? choices.first
        guard let core else { return nil }
        let renderer = core.renderers.first { $0.id == settings.preferredRenderer[core.id] } ?? core.renderers.first
        guard let renderer else { return nil }
        return (core, renderer)
    }

    func play(_ game: GameFile, fresh: Bool = false) {
        guard playing == nil, launch == nil else { return }
        guard let games, let (core, renderer) = core(for: game) else { notice = "No emulator is set up for \(game.console.name)."; return }
        launch = LaunchState(title: game.title, detail: "Getting ready", fraction: 0)
        launchTask = Task {
            do {
                let prepared = try await GameLoader(model: self, share: games).prepare(game, core: core) { detail, fraction in
                    Task { @MainActor in if self.launch != nil { self.launch = LaunchState(title: game.title, detail: detail, fraction: fraction) } }
                }
                try Task.checkCancellation()
                let runner = GameRunner(game: game, core: core, renderer: renderer, prepared: prepared, model: self, resume: !fresh)
                self.launch = nil
                self.playing = runner
                library.markPlayed(game.id)
                saveLibrary()
            } catch is CancellationError {
                self.launch = nil
            } catch {
                self.launch = nil
                let plain = (error as? ShareError)?.plainDescription ?? (error as? CoreError)?.plainDescription ?? (error as? GameLoader.Problem)?.message ?? "\(error)"
                self.notice = plain
                log("Launch of \(game.title) failed: \(plain)")
            }
        }
    }

    func cancelLaunch() {
        launchTask?.cancel()
        launch = nil
    }

    /// Called by the runner when the game has been quit and its saves are safe.
    func finishedPlaying(_ runner: GameRunner, seconds: Double) {
        library.markPlayed(runner.game.id, seconds: seconds)
        saveLibrary()
        playing = nil
        Task { await flushLog() }
    }

    func flushLog() async {
        await vault.record(SaveKey(folder: "logs", name: "snowday.log"), data: Data(AppLog.shared.text().utf8))
        await vault.flush()
    }

    /// Adds one game's numbers to the speed report on the share.
    func addBenchmark(_ result: BenchmarkResult) async {
        let key = SaveKey(folder: "reports", name: "speed-report.json")
        var report = BenchmarkReport(app: "\(AppInfo.name) \(AppInfo.version) (\(AppInfo.build))", device: AppInfo.device, system: AppInfo.system)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let old = try? await vault.restore(key), let decoded = try? decoder.decode(BenchmarkReport.self, from: old.data) {
            report.results = decoded.results
        }
        report.results.append(result)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report) { await vault.record(key, data: data) }
        await vault.record(SaveKey(folder: "reports", name: "speed-report.txt"), data: Data(report.text().utf8))
    }
}
