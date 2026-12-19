// Snow Day: per-console button remapping. A map says which console button each physical button presses. It is
// always a reshuffle: giving a button a new job hands its old job to the button that had the new one, so no
// console button is ever left unreachable.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public struct ButtonMap: Codable, Equatable, Sendable {
    /// Physical button (named by its libretro position) to the console button it presses. Missing means itself.
    public private(set) var targets: [UInt32: UInt32]

    public init() { targets = [:] }

    public var isStandard: Bool { targets.allSatisfy { $0.key == $0.value } }

    public func target(of physical: PadState.Button) -> PadState.Button {
        targets[physical.rawValue].flatMap(PadState.Button.init(rawValue:)) ?? physical
    }

    /// The physical button that presses `target` now.
    public func physical(for target: PadState.Button) -> PadState.Button {
        PadState.Button.allCases.first { self.target(of: $0) == target } ?? target
    }

    /// Make `physical` press `target`, and give `physical`'s old job to whichever button pressed `target` before.
    public mutating func assign(_ target: PadState.Button, to physical: PadState.Button) {
        let previousHolder = self.physical(for: target)
        let oldJob = self.target(of: physical)
        targets[physical.rawValue] = target.rawValue
        if previousHolder != physical { targets[previousHolder.rawValue] = oldJob.rawValue }
        targets = targets.filter { $0.key != $0.value }
    }

    /// The pad as the console should see it. Sticks and analog triggers pass through untouched.
    public func apply(_ state: PadState) -> PadState {
        guard !targets.isEmpty else { return state }
        var out = state
        out.buttons = 0
        for button in PadState.Button.allCases where state.isPressed(button) {
            out.set(target(of: button), true)
        }
        return out
    }

    /// The console buttons that can be moved, with their names on that console, in the order a list shows them.
    /// The D-pad isn't here: moving it helps nobody and makes the menus confusing.
    public static func layout(for console: Console) -> [(button: PadState.Button, name: String)] {
        switch console {
        case .nes, .gb, .gbc:
            return [(.a, "A"), (.b, "B"), (.select, "Select"), (.start, "Start")]
        case .snes:
            return [(.a, "A"), (.b, "B"), (.x, "X"), (.y, "Y"), (.l, "L"), (.r, "R"), (.select, "Select"), (.start, "Start")]
        case .gba:
            return [(.a, "A"), (.b, "B"), (.l, "L"), (.r, "R"), (.select, "Select"), (.start, "Start")]
        case .ps1:
            return [(.b, "Cross"), (.a, "Circle"), (.y, "Square"), (.x, "Triangle"), (.l, "L1"), (.r, "R1"),
                    (.l2, "L2"), (.r2, "R2"), (.l3, "L3"), (.r3, "R3"), (.select, "Select"), (.start, "Start")]
        case .n64:
            // Mupen64Plus-Next's own layout. The C buttons are on the right stick and stay there.
            return [(.b, "A"), (.y, "B"), (.l2, "Z"), (.l, "L"), (.r, "R"), (.start, "Start")]
        case .gamecube:
            return []
        }
    }
}
