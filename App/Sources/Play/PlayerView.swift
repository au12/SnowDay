// Snow Day: the screen a game plays on, and its pause menu.
// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit
import GameController
import RetroKit

final class MetalView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    override var canBecomeFocused: Bool { true }
}

/// While a game runs, controller presses go to the game and not to the system's focus engine.
final class PlayerController: GCEventViewController {
    var runner: GameRunner?
    private var started = false

    override func loadView() {
        let view = MetalView()
        view.backgroundColor = .black
        self.view = view
        controllerUserInteractionEnabled = false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let layer = view.layer as? CAMetalLayer else { return }
        let scale = view.window?.screen.nativeScale ?? 1
        layer.drawableSize = CGSize(width: view.bounds.width * scale, height: view.bounds.height * scale)
        if !started, view.bounds.width > 0 {
            started = true
            runner?.start(layer: layer)
        }
    }
}

struct PlayerSurface: UIViewControllerRepresentable {
    let runner: GameRunner
    let paused: Bool

    func makeUIViewController(context: Context) -> PlayerController {
        let controller = PlayerController()
        controller.runner = runner
        return controller
    }

    func updateUIViewController(_ controller: PlayerController, context: Context) {
        controller.controllerUserInteractionEnabled = paused
    }
}

struct PlayerView: View {
    @ObservedObject var runner: GameRunner
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerSurface(runner: runner, paused: runner.paused).ignoresSafeArea()
            if runner.showReadout, !runner.readout.isEmpty {
                VStack {
                    HStack {
                        Text(runner.readout).font(.system(size: 22, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.good).padding(10).background(Color.black.opacity(0.7))
                        Spacer()
                    }
                    Spacer()
                }
                .padding(40)
            }
            if runner.fastForward {
                VStack { HStack { Spacer(); PixelLabel(">> FAST", size: 20, color: Theme.warn).padding(40) }; Spacer() }
            }
            if let failure = runner.failure {
                VStack(spacing: 26) {
                    PixelLabel("THAT DIDN'T START", size: 24, color: Theme.warn)
                    Text(failure).font(Theme.body(32)).foregroundStyle(Theme.text).multilineTextAlignment(.center).frame(maxWidth: 1200)
                    Button("Back to the games") { runner.dismissFailure() }.buttonStyle(FlatButtonStyle(accent: Theme.pink)).font(Theme.body(28, weight: .semibold))
                }
                .padding(60).background(Theme.night)
            } else if runner.paused {
                PauseMenu(runner: runner)
            }
        }
        // If a press reaches the interface while playing, it must not close the app. A pad's B button is the game's;
        // the remote's Menu button pauses.
        .onExitCommand {
            if runner.failure != nil { runner.dismissFailure() }
            else if runner.paused { runner.setPaused(false) }
            else if !ControllerHub.shared.anyBackButtonHeld { runner.setPaused(true) }
        }
    }
}

struct PauseMenu: View {
    @ObservedObject var runner: GameRunner
    @State private var page: Page = .main
    @State private var thumbs: [Int: UIImage] = [:]
    @FocusState private var focused: Bool

    enum Page { case main, save, load, options, discs, cheats }

    private var accent: Color { runner.game.console.color }

    var body: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            HStack(alignment: .top, spacing: 60) {
                VStack(alignment: .leading, spacing: 14) {
                    PixelLabel("PAUSED · \(runner.game.console.name.uppercased())", size: 18, color: accent)
                    Text(runner.game.title).font(.system(size: 54, weight: .heavy)).foregroundStyle(Theme.text).lineLimit(2)
                    if let message = runner.message { Text(message).font(Theme.body(26)).foregroundStyle(Theme.good) }
                    Spacer().frame(height: 10)
                    switch page {
                    case .main: main
                    case .save: slotList(saving: true)
                    case .load: slotList(saving: false)
                    case .options: optionList
                    case .discs: discList
                    case .cheats: CheatsPage(runner: runner, accent: accent) { page = .main }
                    }
                }
                .font(Theme.body(28, weight: .semibold))
                .frame(width: 760, alignment: .leading)
                Spacer()
                VStack(alignment: .trailing, spacing: 14) {
                    if !runner.readout.isEmpty { Text(runner.readout).font(.system(size: 22, weight: .medium, design: .monospaced)).foregroundStyle(Theme.dim) }
                    Text("\(runner.core.name) · \(runner.rendererChoice.name)").font(Theme.body(24)).foregroundStyle(Theme.dim)
                    Spacer()
                    KeyHint(key: "B", label: "Back to the game")
                    Text("Select and Start together pause").font(Theme.body(24)).foregroundStyle(Theme.dim)
                    if runner.game.console.supportsRewind { Text("Hold the left trigger to rewind, the right to fast-forward").font(Theme.body(24)).foregroundStyle(Theme.dim) }
                }
            }
            .padding(.horizontal, 100).padding(.vertical, 80)
        }
        .task(id: page) { if page == .save || page == .load { await loadThumbs() } }
    }

    private func item(_ title: String, _ value: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if let value { Text(value).fontWeight(.regular) }
            }
            .frame(width: 640)
        }
        .buttonStyle(FlatButtonStyle(accent: accent))
    }

    @ViewBuilder
    private var main: some View {
        item("Resume") { runner.setPaused(false) }
        item("Save") { page = .save }
        item("Load") { page = .load }
        item("Fast-forward", runner.fastForward ? "On" : "Off") { runner.toggleFastForward() }
        item("Picture", runner.filter.label) {
            let all = PictureFilter.allCases
            runner.setFilter(all[(all.firstIndex(of: runner.filter)! + 1) % all.count])
        }
        item("Speed readout", runner.showReadout ? "On" : "Off") { runner.showReadout.toggle() }
        if runner.game.console.supportsRewind {
            item("Run-ahead", runner.runAhead == 0 ? "Off" : runner.runAhead == 1 ? "1 frame" : "2 frames") { runner.cycleRunAhead() }
        }
        if runner.diskCount > 1 { item("Change disc", "Disc \(runner.diskIndex + 1) of \(runner.diskCount)") { page = .discs } }
        if !runner.options.isEmpty { item("Options for this game") { page = .options } }
        if runner.supportsCheats {
            let on = runner.cheats.filter(\.enabled).count
            item("Cheats", on == 0 ? (runner.cheats.isEmpty ? "None" : "All off") : "\(on) on") { page = .cheats }
        }
        item("Restart the game") { runner.reset(); runner.setPaused(false) }
        item("Quit") { runner.quit() }
    }

    private func slotList(saving: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(1...GameRunner.slotCount, id: \.self) { slot in
                Button {
                    if saving { runner.saveState(slot: slot); page = .main } else { runner.loadState(slot: slot); runner.setPaused(false) }
                } label: {
                    HStack(spacing: 20) {
                        Group {
                            if let image = thumbs[slot] { Image(uiImage: image).interpolation(.none).resizable().aspectRatio(contentMode: .fit) } else { Theme.line }
                        }
                        .frame(width: 128, height: 96)
                        Text("Slot \(slot)")
                        Spacer()
                        Text(runner.slots[slot] == nil ? "Empty" : "Saved").fontWeight(.regular)
                    }
                    .frame(width: 640)
                }
                .buttonStyle(FlatButtonStyle(accent: accent, padding: EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 28)))
                .disabled(!saving && runner.slots[slot] == nil)
            }
            item("Back") { page = .main }
        }
    }

    private var optionList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                item("Back") { page = .main }
                ForEach(runner.options.filter { $0.values.count > 1 }) { option in
                    item(option.label, label(option)) {
                        let i = option.values.firstIndex(of: option.value) ?? 0
                        runner.setOption(option.key, option.values[(i + 1) % option.values.count])
                    }
                }
            }
            .padding(10)
        }
        .frame(maxHeight: 700)
    }

    private func label(_ option: CoreOption) -> String {
        let i = option.values.firstIndex(of: option.value) ?? 0
        return i < option.valueLabels.count ? option.valueLabels[i] : option.value
    }

    private var discList: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<max(runner.diskCount, 1), id: \.self) { index in
                item("Disc \(index + 1)", index == runner.diskIndex ? "In the console" : nil) { runner.changeDisk(to: index); page = .main }
            }
            item("Back") { page = .main }
        }
    }

    private func loadThumbs() async {
        for slot in 1...GameRunner.slotCount where thumbs[slot] == nil {
            if let data = await runner.thumbnail(slot: slot), let image = UIImage(data: data) { thumbs[slot] = image }
        }
    }
}


/// The pause menu's cheats page: switch codes on and off, add one, remove one.
struct CheatsPage: View {
    @ObservedObject var runner: GameRunner
    let accent: Color
    let back: () -> Void
    @State private var name = ""
    @State private var code = ""
    @State private var removing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                row("Back") { back() }
                ForEach(runner.cheats) { cheat in
                    row(cheat.name.isEmpty ? cheat.code : cheat.name, removing ? "Remove" : (cheat.enabled ? "On" : "Off")) {
                        var list = runner.cheats
                        if removing { list.removeAll { $0.id == cheat.id } } else if let i = list.firstIndex(where: { $0.id == cheat.id }) { list[i].enabled.toggle() }
                        runner.setCheats(list)
                    }
                }
                TextField("Name (optional)", text: $name).font(Theme.body(26)).frame(width: 640)
                TextField("Code, such as SXIOPO or 7E0DBE:09", text: $code).font(Theme.body(26)).frame(width: 640)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                row("Add this code") {
                    let tidy = Cheat.tidy(code)
                    guard !tidy.isEmpty else { return }
                    runner.setCheats(runner.cheats + [Cheat(name: name.trimmingCharacters(in: .whitespaces), code: tidy)])
                    name = ""; code = ""
                }
                if !runner.cheats.isEmpty { row(removing ? "Done removing" : "Remove a code") { removing.toggle() } }
                Text("Codes go to the emulator as typed: Game Genie, Action Replay, GameShark or address:value, whichever it reads. A wrong code can make a game misbehave; switch it off or restart the game.")
                    .font(Theme.body(20)).foregroundStyle(Theme.dim).frame(width: 640, alignment: .leading)
            }
        }
    }

    private func row(_ title: String, _ value: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                if let value { Text(value).fontWeight(.regular) }
            }
            .frame(width: 640)
        }
        .buttonStyle(FlatButtonStyle(accent: accent))
    }
}
