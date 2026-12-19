// Snow Day: the controllers screen. Shows the connected pads and lets each console's buttons be moved around.
// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import RetroKit

struct ControllersView: View {
    let close: () -> Void
    @EnvironmentObject private var model: AppModel
    @State private var console: Console = .snes
    @State private var learning: PadState.Button?
    @State private var waitForRelease = true
    @State private var names: [String] = []

    private let consoles: [Console] = [.nes, .snes, .gb, .gbc, .gba, .ps1, .n64]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PixelLabel("CONTROLLERS", size: 30, color: Theme.ice).padding(.bottom, 6)
            Text(names.isEmpty ? "No controller is connected. Pair one in the Apple TV's Settings, under Remotes and Devices."
                               : names.enumerated().map { "Player \($0.offset + 1): \($0.element)" }.joined(separator: "   "))
                .font(Theme.body(26)).foregroundStyle(names.isEmpty ? Theme.warn : Theme.dim)

            HStack(spacing: 14) {
                ForEach(consoles, id: \.self) { c in
                    Button { console = c; learning = nil } label: { Text(c.short).font(Theme.pixel(18)) }
                        .buttonStyle(FlatButtonStyle(accent: c.color, fill: c == console ? Theme.line : Theme.panel))
                }
            }
            .padding(.vertical, 8)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible(), spacing: 20)], alignment: .leading, spacing: 14) {
            ForEach(ButtonMap.layout(for: console), id: \.button) { entry in
                let held = map.physical(for: entry.button)
                Button { learning = entry.button; waitForRelease = true } label: {
                    HStack {
                        Text(entry.name).font(Theme.body(28, weight: .semibold))
                        Spacer()
                        if learning == entry.button {
                            Text("Press a button…").font(Theme.body(26)).foregroundStyle(Theme.warn)
                        } else {
                            if let symbol = ControllerHub.shared.symbol(for: held) {
                                Image(systemName: symbol).font(.system(size: 30, weight: .semibold))
                            }
                            Text(PadNames.name(held)).font(Theme.body(24)).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(FlatButtonStyle(accent: console.color, padding: EdgeInsets(top: 14, leading: 24, bottom: 14, trailing: 24)))
            }
            }
            .frame(maxWidth: 1600)

            HStack(spacing: 18) {
                Button("Standard layout") { model.updateSettings { $0.buttonMaps[console.rawValue] = nil } }
                    .buttonStyle(FlatButtonStyle()).font(Theme.body(26, weight: .semibold))
                Button("Back", action: close).buttonStyle(FlatButtonStyle()).font(Theme.body(26, weight: .semibold))
            }
            .padding(.top, 10)
            Text("Choose a \(console.name) button, then press the one you want for it. The button it replaces takes the old job.")
                .font(Theme.body(22)).foregroundStyle(Theme.dim).frame(maxWidth: 1600, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 80).padding(.vertical, 40)
        .onAppear { names = ControllerHub.shared.names }
        .onExitCommand { if learning != nil { learning = nil } else { close() } }
        // Listen for the next press while a button is being learned. The press that chose the row is let go first.
        .onReceive(Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()) { _ in
            guard let target = learning else { return }
            var held = ControllerHub.shared.heldOnAnyPad(console: console)
            held.subtract([.up, .down, .left, .right])
            if console.supportsRewind { held.subtract([.l2, .r2]) }   // the triggers rewind and fast-forward there
            if waitForRelease { if held.isEmpty { waitForRelease = false }; return }
            guard let pressed = held.first else { return }
            model.updateSettings { settings in
                var m = settings.buttonMaps[console.rawValue] ?? ButtonMap()
                m.assign(target, to: pressed)
                settings.buttonMaps[console.rawValue] = m.isStandard ? nil : m
            }
            learning = nil
        }
    }

    private var map: ButtonMap { model.settings.buttonMaps[console.rawValue] ?? ButtonMap() }
}

/// Plain names for the physical buttons, by where they sit, for pads whose symbol tvOS doesn't know.
enum PadNames {
    static func name(_ button: PadState.Button) -> String {
        switch button {
        case .b: return "Bottom button"
        case .a: return "Right button"
        case .y: return "Left button"
        case .x: return "Top button"
        case .l: return "Left shoulder"
        case .r: return "Right shoulder"
        case .l2: return "Left trigger"
        case .r2: return "Right trigger"
        case .l3: return "Left stick press"
        case .r3: return "Right stick press"
        case .start: return "Menu button"
        case .select: return "Options button"
        case .up: return "Up"
        case .down: return "Down"
        case .left: return "Left"
        case .right: return "Right"
        }
    }
}
