// Snow Day: the look. Near-black, flat, pixel type for headings only, one accent colour per console.
// Nothing here uses the system's button styles, so no glass and no 3D chrome.
// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit
import RetroKit

enum Theme {
    static let night = Color(red: 10 / 255, green: 12 / 255, blue: 24 / 255)
    static let panel = Color(red: 20 / 255, green: 22 / 255, blue: 36 / 255)
    static let line = Color(red: 42 / 255, green: 45 / 255, blue: 64 / 255)
    static let text = Color(red: 237 / 255, green: 239 / 255, blue: 247 / 255)
    static let dim = Color(red: 162 / 255, green: 166 / 255, blue: 184 / 255)
    static let ice = Color(red: 240 / 255, green: 246 / 255, blue: 255 / 255)
    static let pink = Color(red: 240 / 255, green: 108 / 255, blue: 168 / 255)
    static let good = Color(red: 91 / 255, green: 214 / 255, blue: 138 / 255)
    static let warn = Color(red: 245 / 255, green: 197 / 255, blue: 66 / 255)

    static func pixel(_ size: CGFloat) -> Font { .custom("PressStart2P-Regular", size: size) }
    static func body(_ size: CGFloat = 29, weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension Console {
    var color: Color { Color(hex: accent) }
}

/// The flat button every screen uses. Focus fills it with the accent; nothing else moves or shines.
struct FlatButtonStyle: ButtonStyle {
    var accent: Color = Theme.ice
    var padding: EdgeInsets = EdgeInsets(top: 18, leading: 28, bottom: 18, trailing: 28)
    var fill: Color = Theme.panel

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, style: self)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let style: FlatButtonStyle
        @Environment(\.isFocused) private var focused
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .padding(style.padding)
                .foregroundStyle(focused ? Theme.night : (enabled ? Theme.text : Theme.dim))
                .background(focused ? style.accent : style.fill)
                .overlay(Rectangle().strokeBorder(focused ? style.accent : Theme.line, lineWidth: 3))
                .scaleEffect(configuration.isPressed ? 0.97 : (focused ? 1.04 : 1))
                .animation(.easeOut(duration: 0.12), value: focused)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
        }
    }
}

struct PixelLabel: View {
    let text: String
    var size: CGFloat = 18
    var color: Color = Theme.dim
    init(_ text: String, size: CGFloat = 18, color: Color = Theme.dim) {
        self.text = text
        self.size = size
        self.color = color
    }
    var body: some View { Text(text).font(Theme.pixel(size)).foregroundStyle(color) }
}

/// The Snow Day mark: a pixel snowflake.
struct Snowflake: View {
    var color: Color = Theme.ice
    var shadow: Color? = Theme.pink
    static let rows = [
        "......X......", "...X..X..X...", "....X.X.X....", ".X...XXX...X.", "..X..XXX..X..", "...XXXXXXX...",
        "XXXXXXXXXXXXX",
        "...XXXXXXX...", "..X..XXX..X..", ".X...XXX...X.", "....X.X.X....", "...X..X..X...", "......X......",
    ]

    var body: some View {
        Canvas { context, size in
            let cell = floor(min(size.width, size.height) / 14)
            let offset = max(1, cell / 3)
            for (tint, shift) in [(shadow, offset), (Optional(color), CGFloat(0))] {
                guard let tint else { continue }
                for (r, row) in Snowflake.rows.enumerated() {
                    for (c, ch) in row.enumerated() where ch == "X" {
                        let rect = CGRect(x: CGFloat(c) * cell + shift, y: CGFloat(r) * cell + shift, width: cell, height: cell)
                        context.fill(Path(rect), with: .color(tint))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Slow pixel snow behind the home screen, in the console colours. Quiet enough to read over.
/// True while a game is on screen: the menus underneath stop animating so the emulator gets the whole machine.
private struct QuietKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var quiet: Bool {
        get { self[QuietKey.self] }
        set { self[QuietKey.self] = newValue }
    }
}

struct SnowBackground: View {
    @Environment(\.quiet) private var quiet
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private struct Flake { var x: Double; var speed: Double; var phase: Double; var size: Double; var color: Color }
    private let flakes: [Flake] = {
        var rng = SystemRandomNumberGenerator()
        let colors = Console.allCases.map { $0.color.opacity(0.55) } + Array(repeating: Theme.line, count: 10)
        return (0..<70).map { _ in
            Flake(x: Double.random(in: 0...1, using: &rng), speed: Double.random(in: 0.012...0.05, using: &rng),
                  phase: Double.random(in: 0...1, using: &rng), size: Double([6, 6, 8, 10].randomElement(using: &rng)!),
                  color: colors.randomElement(using: &rng)!)
        }
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: quiet || reduceMotion)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                for flake in flakes {
                    let y = (flake.phase + t * flake.speed).truncatingRemainder(dividingBy: 1)
                    // Snap to a grid so the snow moves in pixel steps, like a sprite.
                    let px = (flake.x * size.width / 8).rounded() * 8
                    let py = (y * (size.height + 20) / 4).rounded() * 4 - 10
                    context.fill(Path(CGRect(x: px, y: py, width: flake.size, height: flake.size)), with: .color(flake.color))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The flicker between consoles: a burst of TV snow, then the channel number in the corner like an old set.
struct ChannelFlicker: View {
    let console: Console
    @State private var started = Date()

    var body: some View {
        TimelineView(.animation) { timeline in
            let age = timeline.date.timeIntervalSince(started)
            ZStack(alignment: .topTrailing) {
                if age < 0.22 {
                    Canvas { context, size in
                        var rng = SystemRandomNumberGenerator()
                        let cell: CGFloat = 12
                        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                        for row in 0..<Int(size.height / cell) + 1 {
                            for col in 0..<Int(size.width / cell) + 1 where UInt8.random(in: 0...255, using: &rng) > 120 {
                                let v = Double.random(in: 0.25...0.95, using: &rng)
                                context.fill(Path(CGRect(x: CGFloat(col) * cell, y: CGFloat(row) * cell, width: cell, height: cell)),
                                             with: .color(Color(white: v)))
                            }
                        }
                    }
                }
                Text(String(format: "CH %02d", console.channel))
                    .font(Theme.pixel(34))
                    .foregroundStyle(Color(red: 124 / 255, green: 252 / 255, blue: 138 / 255))
                    .padding(.top, 70)
                    .padding(.trailing, 90)
                    .opacity(age < 1.1 ? 1 : 0)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear { started = Date() }
    }
}

/// A cover drawn from the game's name, for games whose box art isn't cached yet: a flat block in the console's
/// colour family with the title set in pixels.
struct GeneratedCover: View {
    let game: GameFile

    private var hue: (Color, Color) {
        var hash: UInt32 = 2166136261
        for b in game.title.utf8 { hash = (hash ^ UInt32(b)) &* 16777619 }
        let shift = Double(hash % 60) / 600 - 0.05
        let base = game.console.color
        return (base.opacity(0.9), Color(hue: Double((hash >> 8) % 360) / 360 + shift, saturation: 0.5, brightness: 0.35))
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            hue.1
            VStack(alignment: .leading, spacing: 0) {
                Rectangle().fill(hue.0).frame(height: 14)
                Spacer()
            }
            Text(game.title.uppercased())
                .font(Theme.pixel(15))
                .foregroundStyle(Theme.ice)
                .lineSpacing(8)
                .lineLimit(4)
                .padding(14)
        }
    }
}

/// The game's box art once it has been found, the generated cover until then (and for good if there is none).
struct CoverArt: View {
    let game: GameFile
    @EnvironmentObject private var model: AppModel
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            GeneratedCover(game: game)
            if let image {
                Color.black
                Image(uiImage: image).resizable().interpolation(.medium).scaledToFit()
            }
        }
        .clipped()
        .task(id: game.id) {
            guard image == nil, let data = await model.art.art(for: game), let picture = UIImage(data: data) else { return }
            image = picture
        }
    }
}

/// Small round glyph for a controller button in a hint line.
struct KeyHint: View {
    let key: String
    let label: String
    var body: some View {
        HStack(spacing: 12) {
            Text(key).font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.text)
                .frame(width: 38, height: 38).overlay(Circle().strokeBorder(Theme.dim, lineWidth: 2))
            Text(label).font(Theme.body(26)).foregroundStyle(Theme.dim)
        }
    }
}
