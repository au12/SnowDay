// Snow Day: the home screen. Focus starts on Resume, so the last game is two presses from the Apple TV's
// home screen: open the app, press once.
// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import GameController
import RetroKit

enum Route: Hashable {
    case console(Console)
    case search
    case settings
}

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @State private var path: [Route] = []
    @State private var flicker: Console?
    @State private var padCount = 0
    @FocusState private var focus: Spot?

    enum Spot: Hashable { case resume, console(Console) }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Theme.night.ignoresSafeArea()
                SnowBackground().ignoresSafeArea()
                VStack(alignment: .leading, spacing: 0) {
                    header
                    continueBlock.padding(.top, 44)
                    PixelLabel("CONSOLES", size: 16).padding(.top, 50)
                    consoleRow.padding(.top, 16)
                    if !model.library.recents().isEmpty {
                        PixelLabel("RECENT", size: 16).padding(.top, 44)
                        recentRow.padding(.top, 16)
                    }
                    Spacer(minLength: 0)
                    footer
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 56)
                if let flicker { ChannelFlicker(console: flicker) }
            }
            .defaultFocus($focus, startSpot)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .console(let console): ConsoleView(console: console)
                case .search: SearchView()
                case .settings: SettingsView()
                }
            }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in padCount = ControllerHub.shared.count }
        .onAppear {
            padCount = ControllerHub.shared.count
            #if targetEnvironment(simulator)
            // CI opens a screen directly to take its picture.
            switch UserDefaults.standard.string(forKey: "SnowDayScreen") {
            case "console": path = [.console(model.library.consolesWithGames.first ?? .nes)]
            case "search": path = [.search]
            case "settings", "controllers": path = [.settings]
            default: break
            }
            #endif
        }
    }

    private var startSpot: Spot? {
        model.library.lastPlayed != nil ? Spot.resume : Spot.console(model.library.consolesWithGames.first ?? .nes)
    }

    private var header: some View {
        HStack(spacing: 18) {
            Snowflake().frame(width: 56, height: 56)
            Text("SNOW DAY").font(Theme.pixel(28)).foregroundStyle(Theme.ice)
            Spacer()
            Button { path.append(.search) } label: { Text("Search").font(Theme.body(26, weight: .semibold)) }
                .buttonStyle(FlatButtonStyle())
            Button { path.append(.settings) } label: { Text("Settings").font(Theme.body(26, weight: .semibold)) }
                .buttonStyle(FlatButtonStyle())
        }
    }

    @ViewBuilder
    private var continueBlock: some View {
        if let game = model.library.lastPlayed {
            let record = model.library.record(game.id)
            HStack(alignment: .center, spacing: 48) {
                VStack(alignment: .leading, spacing: 16) {
                    PixelLabel("CONTINUE · \(game.console.name.uppercased())", size: 18, color: game.console.color)
                    Text(game.title).font(.system(size: 84, weight: .heavy)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.5)
                    Text(HomeView.played(record) + (model.saveStatus.pendingFolders.contains(game.saveFolder) ? " · not backed up yet" : ""))
                        .font(Theme.body(30)).foregroundStyle(Theme.dim)
                }
                Spacer()
                Button { model.play(game) } label: {
                    HStack(spacing: 18) {
                        Image(systemName: "play.fill").font(.system(size: 26, weight: .bold))
                        Text("RESUME").font(Theme.pixel(24))
                    }
                }
                .buttonStyle(FlatButtonStyle(accent: game.console.color, padding: EdgeInsets(top: 30, leading: 40, bottom: 30, trailing: 40), fill: game.console.color.opacity(0.22)))
                .focused($focus, equals: .resume)
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                PixelLabel(model.scanning ? "LOOKING THROUGH YOUR SHARE" : "PICK A CONSOLE", size: 18, color: Theme.pink)
                Text(model.scanning ? "\(model.scanCount) files so far" : (model.library.games.isEmpty ? "No games found yet" : "\(model.library.games.count) games ready"))
                    .font(.system(size: 64, weight: .heavy)).foregroundStyle(Theme.text)
            }
        }
    }

    static func played(_ record: GameRecord) -> String {
        var parts: [String] = []
        if let last = record.lastPlayed {
            if Date().timeIntervalSince(last) < 60 {
                parts.append("Played just now")
            } else {
                let formatter = RelativeDateTimeFormatter()
                formatter.unitsStyle = .full
                parts.append("Played " + formatter.localizedString(for: last, relativeTo: Date()))
            }
        }
        let minutes = Int(record.secondsPlayed / 60)
        if minutes >= 60 { parts.append("\(minutes / 60) h \(minutes % 60) min in") } else if minutes > 0 { parts.append("\(minutes) min in") } else if record.secondsPlayed > 0 { parts.append("under a minute in") }
        return parts.joined(separator: " · ")
    }

    private var consoleRow: some View {
        HStack(spacing: 20) {
            ForEach(Console.allCases, id: \.self) { console in
                let count = model.library.games(for: console).count
                Button { open(console) } label: {
                    VStack(spacing: 14) {
                        Text(console.short).font(Theme.pixel(24))
                        Text(count == 1 ? "1 game" : "\(count) games").font(Theme.body(22)).opacity(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 100)
                }
                .buttonStyle(ConsoleTileStyle(color: console.color))
                .focused($focus, equals: .console(console))
                .disabled(count == 0)
                .opacity(count == 0 ? 0.35 : 1)
            }
        }
    }

    private var recentRow: some View {
        HStack(spacing: 16) {
            ForEach(model.library.recents(limit: 6).dropFirst()) { game in
                Button { model.play(game) } label: {
                    Text(game.title).font(Theme.body(28)).lineLimit(1)
                }
                .buttonStyle(FlatButtonStyle(accent: game.console.color, padding: EdgeInsets(top: 16, leading: 26, bottom: 16, trailing: 26)))
            }
        }
    }

    /// Boot-check lines that are also the live status of the share, the saves and the pads.
    private var footer: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                statusLine("SHARE", model.shareLabel ?? model.settings.games?.displayName ?? "not set up", ok: model.shareOnline, bad: "AWAY")
                statusLine("SAVES", saveText, ok: model.saveStatus.pending == 0, bad: "WAITING")
                statusLine("PADS ", padCount == 0 ? "none connected" : "\(padCount) connected", ok: padCount > 0, bad: "NONE")
            }
            Spacer()
            if let notice = model.notice {
                Text(notice).font(Theme.body(24)).foregroundStyle(Theme.warn).multilineTextAlignment(.trailing).frame(maxWidth: 760, alignment: .trailing)
            }
        }
    }

    private var saveText: String {
        if model.saveStatus.pending > 0 { return "\(model.saveStatus.pending) not backed up yet" }
        if let last = model.saveStatus.lastBackup {
            if Date().timeIntervalSince(last) < 60 { return "backed up just now" }
            return "backed up " + RelativeDateTimeFormatter().localizedString(for: last, relativeTo: Date())
        }
        return "all backed up"
    }

    private func statusLine(_ name: String, _ value: String, ok: Bool, bad: String) -> some View {
        HStack(spacing: 18) {
            Text(name).foregroundStyle(Theme.dim)
            Text(value).foregroundStyle(Theme.dim)
            Text(ok ? "OK" : bad).foregroundStyle(ok ? Theme.good : Theme.warn)
        }
        .font(.system(size: 24, weight: .medium, design: .monospaced))
    }

    /// Changing channel: a burst of static, then the console's games.
    private func open(_ console: Console) {
        flicker = console
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { path.append(.console(console)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { if flicker == console { flicker = nil } }
    }
}

/// Console tiles show their own colour at rest and fill with it when focused.
struct ConsoleTileStyle: ButtonStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View { Tile(configuration: configuration, color: color) }

    private struct Tile: View {
        let configuration: ButtonStyleConfiguration
        let color: Color
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .padding(.vertical, 22)
                .foregroundStyle(focused ? Theme.night : color)
                .background(focused ? color : Theme.panel)
                .overlay(Rectangle().strokeBorder(focused ? color : Theme.line, lineWidth: 3))
                .scaleEffect(focused ? 1.08 : 1)
                .offset(y: focused ? -8 : 0)
                .animation(.interpolatingSpring(stiffness: 420, damping: 16), value: focused)
        }
    }
}

/// One console's games.
struct ConsoleView: View {
    let console: Console
    @EnvironmentObject private var model: AppModel
    @State private var chosen: GameFile?

    private var games: [GameFile] {
        let all = model.library.games(for: console)
        let favorites = all.filter { model.library.record($0.id).favorite }
        return favorites + all.filter { !model.library.record($0.id).favorite }
    }

    var body: some View {
        ZStack {
            Theme.night.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline, spacing: 24) {
                    Text(console.name.uppercased()).font(Theme.pixel(34)).foregroundStyle(console.color)
                    Text("\(games.count) games").font(Theme.body(28)).foregroundStyle(Theme.dim)
                    Spacer()
                    KeyHint(key: "A", label: "Play")
                    Text("Hold for more").font(Theme.body(26)).foregroundStyle(Theme.dim)
                }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28), count: 6), spacing: 36) {
                        ForEach(games) { game in
                            GameTile(game: game, chosen: $chosen)
                        }
                    }
                    .padding(.vertical, 24)
                    .padding(.horizontal, 12)
                }
            }
            .padding(.horizontal, 80)
            .padding(.top, 56)
            if let game = chosen { GameActions(game: game, chosen: $chosen) }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct GameTile: View {
    let game: GameFile
    @Binding var chosen: GameFile?
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let record = model.library.record(game.id)
        Button { model.play(game) } label: {
            VStack(alignment: .leading, spacing: 10) {
                CoverArt(game: game).aspectRatio(game.console.usesDiscs ? 1 : 0.82, contentMode: .fit)
                HStack(spacing: 8) {
                    if record.favorite { Image(systemName: "star.fill").font(.system(size: 18)).foregroundStyle(Theme.warn) }
                    Text(game.title).font(Theme.body(24, weight: .semibold)).lineLimit(1)
                }
                if model.saveStatus.pendingFolders.contains(game.saveFolder) {
                    Text("Not backed up yet").font(Theme.body(20)).foregroundStyle(Theme.warn)
                }
            }
        }
        .buttonStyle(CoverStyle(color: game.console.color))
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in chosen = game })
    }
}

struct CoverStyle: ButtonStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View { Cover(configuration: configuration, color: color) }
    private struct Cover: View {
        let configuration: ButtonStyleConfiguration
        let color: Color
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Theme.text : Theme.dim)
                .padding(8)
                .overlay(Rectangle().strokeBorder(focused ? color : .clear, lineWidth: 5))
                .scaleEffect(focused ? 1.07 : 1)
                .offset(y: focused ? -10 : 0)
                .animation(.interpolatingSpring(stiffness: 380, damping: 18), value: focused)
        }
    }
}

/// What holding a game opens: plain choices on a flat panel.
struct GameActions: View {
    let game: GameFile
    @Binding var chosen: GameFile?
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.78).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                Text(game.title).font(.system(size: 48, weight: .heavy)).foregroundStyle(Theme.text)
                Text(([game.console.name] + game.tags).joined(separator: " · ")).font(Theme.body(26)).foregroundStyle(Theme.dim)
                Button("Resume") { chosen = nil; model.play(game) }.buttonStyle(FlatButtonStyle(accent: game.console.color))
                Button("Start from the beginning") { chosen = nil; model.play(game, fresh: true) }.buttonStyle(FlatButtonStyle(accent: game.console.color))
                Button(model.library.record(game.id).favorite ? "Remove from favorites" : "Add to favorites") {
                    model.library.toggleFavorite(game.id)
                    model.saveLibrary()
                    chosen = nil
                }.buttonStyle(FlatButtonStyle(accent: game.console.color))
                Button("Close") { chosen = nil }.buttonStyle(FlatButtonStyle())
            }
            .font(Theme.body(28, weight: .semibold))
            .padding(48)
            .frame(width: 820, alignment: .leading)
            .background(Theme.panel)
            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 3))
        }
        .onExitCommand { chosen = nil }
    }
}

struct SearchView: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""
    @State private var chosen: GameFile?

    var body: some View {
        ZStack {
            Theme.night.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 28) {
                PixelLabel("SEARCH", size: 30, color: Theme.ice)
                TextField("Type a game's name", text: $query)
                    .font(Theme.body(32))
                    .textFieldStyle(.plain)
                    .padding(20)
                    .background(Theme.panel)
                    .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 3))
                    .frame(maxWidth: 900)
                let results = model.library.search(query)
                if query.isEmpty {
                    Text("Typos are fine.").font(Theme.body(28)).foregroundStyle(Theme.dim)
                } else if results.isEmpty {
                    Text("Nothing matches \"\(query)\".").font(Theme.body(28)).foregroundStyle(Theme.dim)
                }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28), count: 6), spacing: 36) {
                        ForEach(results) { game in GameTile(game: game, chosen: $chosen) }
                    }
                    .padding(.vertical, 24).padding(.horizontal, 12)
                }
            }
            .padding(.horizontal, 80).padding(.top, 56)
            if let game = chosen { GameActions(game: game, chosen: $chosen) }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}
