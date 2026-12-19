// Snow Day: first-run setup and the one short settings screen.
// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import RetroKit

/// Find the server, sign in, pick the share and the folder. Used for the games and, when the games share is
/// read-only, a second time for a place to keep saves.
struct SetupView: View {
    enum Purpose { case games, saves }
    var purpose: Purpose = .games
    var onDone: (() -> Void)?

    @EnvironmentObject private var model: AppModel
    @StateObject private var browser = ServerBrowser()
    @State private var step = 0
    @State private var host = ""
    @State private var user = ""
    @State private var password = ""
    @State private var shares: [String] = []
    @State private var share = ""
    @State private var folder = ""
    @State private var folders: [String] = []
    @State private var busy = false
    @State private var problem: String?
    @State private var needSaves = false

    var body: some View {
        ZStack {
            Theme.night.ignoresSafeArea()
            SnowBackground().ignoresSafeArea()
            if needSaves {
                SetupView(purpose: .saves, onDone: onDone)
            } else {
                VStack(alignment: .leading, spacing: 26) {
                    HStack(spacing: 18) {
                        Snowflake().frame(width: 56, height: 56)
                        Text("SNOW DAY").font(Theme.pixel(28)).foregroundStyle(Theme.ice)
                    }
                    Text(title).font(.system(size: 58, weight: .heavy)).foregroundStyle(Theme.text)
                    Text(subtitle).font(Theme.body(30)).foregroundStyle(Theme.dim).frame(maxWidth: 1300, alignment: .leading)
                    content
                    if busy { Text("Working…").font(Theme.body(28)).foregroundStyle(Theme.dim) }
                    if let problem { Text(problem).font(Theme.body(28)).foregroundStyle(Theme.warn).frame(maxWidth: 1300, alignment: .leading) }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 80).padding(.vertical, 56)
            }
        }
        .onAppear {
            browser.start()
            if purpose == .saves, let games = model.settings.games {
                host = games.host
                user = games.user ?? ""
                password = Keychain.get(account: games.keychainAccount) ?? ""
            }
        }
        .onDisappear { browser.stop() }
    }

    private var title: String {
        if purpose == .saves { return step < 2 ? "Where should saves go?" : (step == 2 ? "Pick a share for saves" : "Pick a folder for saves") }
        switch step {
        case 0: return "Where are your games?"
        case 1: return "Sign in to \(host)"
        case 2: return "Pick the share"
        default: return "Pick the games folder"
        }
    }

    private var subtitle: String {
        if purpose == .saves && step == 0 { return "Your games share is read-only, so saves need a second place that Snow Day can write to. It can be on the same server." }
        switch step {
        case 0: return "Pick your server, or type its name or address."
        case 1: return "Use a user name and password that can open the share. The password is kept in the Apple TV's Keychain."
        case 2: return "These are the shares \(host) offers."
        default: return "Snow Day looks through this folder and everything inside it. Console folders such as SNES, N64 or PSX help it sort things."
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case 0:
            VStack(alignment: .leading, spacing: 16) {
                ForEach(browser.servers) { server in
                    Button(server.name) { host = server.host; step = 1 }.buttonStyle(FlatButtonStyle(accent: Theme.pink))
                }
                if browser.servers.isEmpty { Text("Looking for servers on your network…").font(Theme.body(26)).foregroundStyle(Theme.dim) }
                field("Server name or address, for example tower.local", text: $host)
                Button("Next") { step = 1 }.buttonStyle(FlatButtonStyle(accent: Theme.pink)).disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .font(Theme.body(28, weight: .semibold))
        case 1:
            VStack(alignment: .leading, spacing: 16) {
                field("User name", text: $user)
                SecureField("Password", text: $password)
                    .font(Theme.body(30)).textFieldStyle(.plain).padding(20).background(Theme.panel)
                    .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 3)).frame(maxWidth: 900)
                Button("Next") { Task { await loadShares() } }.buttonStyle(FlatButtonStyle(accent: Theme.pink))
                Button("Back") { step = 0; problem = nil }.buttonStyle(FlatButtonStyle())
            }
            .font(Theme.body(28, weight: .semibold))
        case 2:
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(shares, id: \.self) { name in
                        Button(name) { share = name; folder = ""; Task { await loadFolders() } }.buttonStyle(FlatButtonStyle(accent: Theme.pink))
                    }
                    Button("Back") { step = 1; problem = nil }.buttonStyle(FlatButtonStyle())
                }
                .font(Theme.body(28, weight: .semibold)).padding(12)
            }
        default:
            VStack(alignment: .leading, spacing: 14) {
                Text("\(host)/\(share)" + (folder.isEmpty ? "" : "/\(folder)")).font(.system(size: 28, weight: .medium, design: .monospaced)).foregroundStyle(Theme.ice)
                Button(purpose == .games ? "Use this folder" : "Keep saves here") { Task { await finish() } }.buttonStyle(FlatButtonStyle(accent: Theme.good))
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !folder.isEmpty {
                            Button("Up one folder") { folder = SharePath.parent(folder); Task { await loadFolders() } }.buttonStyle(FlatButtonStyle())
                        }
                        ForEach(folders, id: \.self) { name in
                            Button(name) { folder = SharePath.join(folder, name); Task { await loadFolders() } }.buttonStyle(FlatButtonStyle(accent: Theme.pink))
                        }
                    }
                    .padding(12)
                }
                Button("Back") { step = 2; problem = nil }.buttonStyle(FlatButtonStyle())
            }
            .font(Theme.body(28, weight: .semibold))
        }
    }

    private func field(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .font(Theme.body(30)).textFieldStyle(.plain).padding(20).background(Theme.panel)
            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 3)).frame(maxWidth: 900)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
    }

    private var cleanHost: String { host.trimmingCharacters(in: .whitespaces) }
    private var address: ShareAddress { ShareAddress(host: cleanHost, share: share, folder: folder, user: user.trimmingCharacters(in: .whitespaces)) }

    private func loadShares() async {
        busy = true; problem = nil
        defer { busy = false }
        let name = user.trimmingCharacters(in: .whitespaces)
        do {
            shares = try await SMBShareClient.shares(host: cleanHost, user: name.isEmpty ? nil : name, password: password)
            if shares.isEmpty { problem = "\(cleanHost) answered but offers no shares to this user." } else { step = 2 }
        } catch {
            let plain = (error as? ShareError)?.plainDescription ?? "\(error)"
            problem = name.isEmpty
                ? "\(plain) This server may not allow guests: enter a user name and password and try again."
                : plain
        }
    }

    private func loadFolders() async {
        busy = true; problem = nil
        defer { busy = false }
        let client = SMBShareClient(address: ShareAddress(host: cleanHost, share: share, folder: folder, user: user.trimmingCharacters(in: .whitespaces)),
                                    password: password, connections: 1)
        do {
            folders = try await client.list("").filter { $0.isDirectory && !$0.name.hasPrefix(".") }.map { $0.name }.sorted { $0.lowercased() < $1.lowercased() }
            step = 3
        } catch {
            problem = (error as? ShareError)?.plainDescription ?? "\(error)"
        }
        await client.disconnect()
    }

    private func finish() async {
        busy = true; problem = nil
        defer { busy = false }
        if purpose == .saves {
            if let message = await model.setSaveLocation(address, password: password) { problem = message } else { onDone?() }
            return
        }
        let result = await model.finishSetup(games: address, password: password)
        if result == "read-only" { needSaves = true } else if let result { problem = result } else { onDone?() }
    }
}

/// One short settings screen. Anything about a single game lives in that game's pause menu instead.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var changingServer = false
    @State private var showLicences = false
    @State private var showControllers = false

    private static let keepSizes: [Int64] = [8, 16, 32]

    var body: some View {
        ZStack {
            Theme.night.ignoresSafeArea()
            if changingServer {
                SetupView(purpose: .games) { changingServer = false }
            } else if showLicences {
                LicencesView { showLicences = false }
            } else if showControllers {
                ControllersView { showControllers = false }
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    PixelLabel("SETTINGS", size: 30, color: Theme.ice).padding(.bottom, 10)
                    row("Games", model.settings.games?.displayName ?? "Not set up") { changingServer = true }
                    row("When I quit a game", keepLabel) { cycleKeep() }
                    row("Picture", model.settings.filter.label) {
                        let all = PictureFilter.allCases
                        let next = all[(all.firstIndex(of: model.settings.filter)! + 1) % all.count]
                        model.updateSettings { $0.filter = next }
                    }
                    row("Speed readout while playing", model.settings.showSpeed ? "On" : "Off") { model.updateSettings { $0.showSpeed.toggle() } }
                    row("Run-ahead on 2D consoles", model.settings.runAhead == 0 ? "Off" : model.settings.runAhead == 1 ? "1 frame" : "2 frames") {
                        model.updateSettings { $0.runAhead = ($0.runAhead + 1) % 3 }
                    }
                    row("Controllers", controllersLabel) { showControllers = true }
                    ForEach([Console.ps1, Console.n64, Console.gamecube], id: \.self) { console in
                        row("\(console.name) emulator", emulatorLabel(console)) { cycleEmulator(console) }
                    }
                    row("Look for new games", model.scanning ? "Looking… \(model.scanCount) files" : "\(model.library.games.count) games found") { Task { await model.rescan() } }
                    row("About and licences", "Snow Day \(AppInfo.version) (\(AppInfo.build))") { showLicences = true }
                    if !model.skipped.isEmpty {
                        Text("\(model.skipped.count) files were skipped. The first: \(model.skipped[0])").font(Theme.body(22)).foregroundStyle(Theme.dim).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 80).padding(.vertical, 56)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        #if targetEnvironment(simulator)
        .onAppear { if UserDefaults.standard.string(forKey: "SnowDayScreen") == "controllers" { showControllers = true } }
        #endif
    }

    private func row(_ name: String, _ value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name).font(Theme.body(30, weight: .semibold))
                Spacer()
                Text(value).font(Theme.body(28)).lineLimit(1)
            }
            .frame(maxWidth: 1300)
        }
        .buttonStyle(FlatButtonStyle(accent: Theme.pink))
    }

    private var controllersLabel: String {
        let pads = ControllerHub.shared.count
        let changed = model.settings.buttonMaps.values.filter { !$0.isStandard }.count
        let padText = pads == 0 ? "None connected" : pads == 1 ? "1 connected" : "\(pads) connected"
        return changed == 0 ? padText : "\(padText) · \(changed) remapped"
    }

    private var keepLabel: String {
        switch model.settings.keep {
        case .deleteOnQuit: return "Delete games when I quit"
        case .keepRecent(let bytes): return "Keep recent games, up to \(bytes >> 30) GB"
        }
    }

    private func cycleKeep() {
        let next: KeepPolicy
        switch model.settings.keep {
        case .deleteOnQuit: next = .keepRecent(maxBytes: SettingsView.keepSizes[0] << 30)
        case .keepRecent(let bytes):
            if let i = SettingsView.keepSizes.firstIndex(of: bytes >> 30), i + 1 < SettingsView.keepSizes.count {
                next = .keepRecent(maxBytes: SettingsView.keepSizes[i + 1] << 30)
            } else {
                next = .deleteOnQuit
            }
        }
        model.updateSettings { $0.keep = next }
        if next == .deleteOnQuit { model.sessions.trimKept(to: 0) }
    }

    private func choices(_ console: Console) -> [(CoreDescriptor, CoreDescriptor.Renderer)] {
        CoreCatalog.cores(for: console).flatMap { core in core.renderers.map { (core, $0) } }
    }

    private func current(_ console: Console) -> Int {
        let list = choices(console)
        let coreID = model.settings.preferredCore[console.rawValue] ?? list.first?.0.id
        let rendererID = coreID.flatMap { model.settings.preferredRenderer[$0] }
        return list.firstIndex { $0.0.id == coreID && (rendererID == nil || $0.1.id == rendererID) } ?? 0
    }

    private func emulatorLabel(_ console: Console) -> String {
        let list = choices(console)
        guard !list.isEmpty else { return "None" }
        let (core, renderer) = list[current(console)]
        return "\(core.name), \(renderer.name)"
    }

    private func cycleEmulator(_ console: Console) {
        let list = choices(console)
        guard !list.isEmpty else { return }
        let (core, renderer) = list[(current(console) + 1) % list.count]
        model.updateSettings {
            $0.preferredCore[console.rawValue] = core.id
            $0.preferredRenderer[core.id] = renderer.id
        }
    }
}

struct LicencesView: View {
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PixelLabel("ABOUT", size: 30, color: Theme.ice)
            Text("Snow Day \(AppInfo.version) is free software under the GNU General Public License, version 3. Its source is at github.com/au12/SnowDay. It comes with no games, BIOS files or game art.")
                .font(Theme.body(26)).foregroundStyle(Theme.text).frame(maxWidth: 1500, alignment: .leading)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(CoreCatalog.all) { core in
                        Text("\(core.name) · \(core.license) · \(core.source)").font(Theme.body(24)).foregroundStyle(Theme.dim)
                    }
                    Text("AMSMB2 and libsmb2 · LGPL-2.1 · github.com/amosavian/AMSMB2").font(Theme.body(24)).foregroundStyle(Theme.dim)
                    Text("LZMA SDK 7z decoder · public domain · Igor Pavlov, 7-zip.org").font(Theme.body(24)).foregroundStyle(Theme.dim)
                    Text("libretro API header · MIT · github.com/libretro/libretro-common").font(Theme.body(24)).foregroundStyle(Theme.dim)
                    Text("Box art · fetched on demand from libretro-thumbnails (github.com/libretro-thumbnails) and kept on your share · the art belongs to its publishers").font(Theme.body(24)).foregroundStyle(Theme.dim)
                    Text("Press Start 2P typeface · SIL Open Font License 1.1 · Cody \"CodeMan38\" Boisclair").font(Theme.body(24)).foregroundStyle(Theme.dim)
                }
                .focusable()
            }
            Button("Back", action: close).buttonStyle(FlatButtonStyle()).font(Theme.body(28, weight: .semibold))
        }
        .padding(.horizontal, 80).padding(.vertical, 56)
        .onExitCommand(perform: close)
    }
}
