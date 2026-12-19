// Snow Day: plays your own games on Apple TV, straight from a share on your home server.
// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import RetroKit

@main
struct SnowDayApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .task { await model.start() }
        }
        .onChange(of: phase) { _, now in
            switch now {
            case .background:
                // Home was pressed. Save now: tvOS may end the app without another word.
                if let runner = model.playing { runner.suspend() } else { Task { await model.vault.flush() } }
            case .active:
                if let runner = model.playing, !runner.comeBack() {
                    // Away for more than half an hour: the copy is gone. Reopen from the saved state.
                    let game = runner.game
                    runner.quit(saveResumeState: false)
                    Task {
                        for _ in 0..<100 where model.playing != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                        model.play(game)
                    }
                }
            default:
                break
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            switch model.stage {
            case .starting:
                ZStack { Theme.night.ignoresSafeArea(); Snowflake().frame(width: 182, height: 182) }
            case .setup:
                SetupView()
            case .home:
                HomeView()
                    .environment(\.quiet, model.playing != nil)
                    .opacity(model.playing == nil ? 1 : 0)
            }
            if let launch = model.launch { LaunchOverlay(state: launch) }
            if let runner = model.playing { PlayerView(runner: runner).id(runner.id) }
        }
    }
}

/// Shown while a game comes over from the share: real progress and a way out.
struct LaunchOverlay: View {
    let state: AppModel.LaunchState
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            Theme.night.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 28) {
                PixelLabel("LOADING", size: 20, color: Theme.pink)
                Text(state.title).font(.system(size: 64, weight: .heavy)).foregroundStyle(Theme.text).lineLimit(2)
                // Twenty blocks that fill like an old loading bar.
                HStack(spacing: 8) {
                    ForEach(0..<20, id: \.self) { i in
                        Rectangle().fill(Double(i) < state.fraction * 20 ? Theme.ice : Theme.line).frame(width: 52, height: 30)
                    }
                }
                Text(state.detail + (state.fraction > 0 ? String(format: " · %.0f%%", state.fraction * 100) : "")).font(Theme.body(28)).foregroundStyle(Theme.dim)
                Button("Cancel") { model.cancelLaunch() }.buttonStyle(FlatButtonStyle(accent: Theme.pink)).font(Theme.body(28, weight: .semibold))
            }
            .padding(100)
        }
        .onExitCommand { model.cancelLaunch() }
    }
}
