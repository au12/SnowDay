// Snow Day: game controllers. Reads up to four pads and turns them into what each console expects.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import GameController
import RetroKit

/// What the runner needs to know each frame beyond the pads themselves.
struct Hotkeys {
    var pause = false
    var rewind = false
    var fastForward = false
}

final class ControllerHub: @unchecked Sendable {
    static let shared = ControllerHub()
    private let lock = NSLock()
    private var pads: [GCController] = []
    private var remoteMenu = false
    private var maps: [Console: ButtonMap] = [:]

    /// The remapped buttons from Settings. Called at launch and whenever they change.
    func setMaps(_ stored: [String: ButtonMap]) {
        var out: [Console: ButtonMap] = [:]
        for (key, map) in stored { if let console = Console(rawValue: key) { out[console] = map } }
        lock.withLock { maps = out }
    }

    private init() {
        let center = NotificationCenter.default
        center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        refresh()
    }

    func refresh() {
        let all = GCController.controllers()
        let full = all.filter { $0.extendedGamepad != nil }
        for (i, pad) in full.enumerated() where i < 4 {
            pad.playerIndex = GCControllerPlayerIndex(rawValue: i) ?? .indexUnset
        }
        // The Siri Remote only works the menus, but its Menu button also pauses a game.
        for remote in all where remote.extendedGamepad == nil {
            remote.microGamepad?.buttonMenu.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed { self?.lock.withLock { self?.remoteMenu = true } }
            }
        }
        lock.withLock { pads = Array(full.prefix(4)) }
    }

    var count: Int { lock.withLock { pads.count } }
    var names: [String] { lock.withLock { pads.map { $0.vendorName ?? "Controller" } } }

    private static func axis(_ value: Float) -> Int16 { Int16(max(-1, min(1, value)) * 32767) }

    /// One pad in libretro's layout: the button nearest your thumb at the bottom is B, right is A, left is Y, top is X.
    func state(port: Int, console: Console) -> PadState {
        let map: ButtonMap? = lock.withLock { maps[console] }
        let raw = physical(port: port, console: console)
        return map?.apply(raw) ?? raw
    }

    /// The buttons held on any pad right now, before remapping. Used by the remapping screen to learn a button.
    func heldOnAnyPad(console: Console) -> Set<PadState.Button> {
        var held = Set<PadState.Button>()
        for port in 0..<4 {
            let s = physical(port: port, console: console)
            for button in PadState.Button.allCases where s.isPressed(button) { held.insert(button) }
        }
        return held
    }

    private func physical(port: Int, console: Console) -> PadState {
        let pad: GCExtendedGamepad? = lock.withLock { port < pads.count ? pads[port].extendedGamepad : nil }
        var s = PadState()
        guard let g = pad else { return s }
        s.set(.b, g.buttonA.isPressed)
        s.set(.a, g.buttonB.isPressed)
        s.set(.y, g.buttonX.isPressed)
        s.set(.x, g.buttonY.isPressed)
        s.set(.l, g.leftShoulder.isPressed)
        s.set(.r, g.rightShoulder.isPressed)
        s.set(.start, g.buttonMenu.isPressed)
        s.set(.select, g.buttonOptions?.isPressed ?? false)
        s.set(.l3, g.leftThumbstickButton?.isPressed ?? false)
        s.set(.r3, g.rightThumbstickButton?.isPressed ?? false)
        let lx = g.leftThumbstick.xAxis.value, ly = g.leftThumbstick.yAxis.value
        // Consoles without an analog stick take the stick as a second D-pad.
        let stickAsPad = !(console == .n64 || console == .ps1 || console == .gamecube)
        s.set(.up, g.dpad.up.isPressed || (stickAsPad && ly > 0.5))
        s.set(.down, g.dpad.down.isPressed || (stickAsPad && ly < -0.5))
        s.set(.left, g.dpad.left.isPressed || (stickAsPad && lx < -0.5))
        s.set(.right, g.dpad.right.isPressed || (stickAsPad && lx > 0.5))
        s.leftX = ControllerHub.axis(lx)
        s.leftY = ControllerHub.axis(-ly)
        s.rightX = ControllerHub.axis(g.rightThumbstick.xAxis.value)
        s.rightY = ControllerHub.axis(-g.rightThumbstick.yAxis.value)
        let lt = g.leftTrigger.value, rt = g.rightTrigger.value
        s.l2 = Int16(lt * 32767)
        s.r2 = Int16(rt * 32767)
        // On the 2D consoles the triggers are rewind and fast-forward, not buttons.
        let triggersAreButtons = !console.supportsRewind
        s.set(.l2, triggersAreButtons && lt > 0.35)
        s.set(.r2, triggersAreButtons && rt > 0.35)
        return s
    }

    /// The symbol tvOS uses for a button on the first pad (a cross on a PlayStation pad, an A on an Xbox pad).
    func symbol(for button: PadState.Button) -> String? {
        guard let g = lock.withLock({ pads.first?.extendedGamepad }) else { return nil }
        let element: GCControllerElement?
        switch button {
        case .b: element = g.buttonA
        case .a: element = g.buttonB
        case .y: element = g.buttonX
        case .x: element = g.buttonY
        case .l: element = g.leftShoulder
        case .r: element = g.rightShoulder
        case .l2: element = g.leftTrigger
        case .r2: element = g.rightTrigger
        case .l3: element = g.leftThumbstickButton
        case .r3: element = g.rightThumbstickButton
        case .start: element = g.buttonMenu
        case .select: element = g.buttonOptions
        case .up, .down, .left, .right: element = g.dpad
        }
        return element?.sfSymbolsName
    }

    /// Raw pad for the GameCube adapter, which keeps the triggers' full travel.
    func extended(port: Int) -> GCExtendedGamepad? {
        lock.withLock { port < pads.count ? pads[port].extendedGamepad : nil }
    }

    func hotkeys(console: Console) -> Hotkeys {
        var keys = Hotkeys()
        let current: [GCController] = lock.withLock {
            if remoteMenu { keys.pause = true; remoteMenu = false }
            return pads
        }
        for pad in current {
            guard let g = pad.extendedGamepad else { continue }
            // Select and Start together pause, as does the pad's own Home button.
            if (g.buttonOptions?.isPressed ?? false) && g.buttonMenu.isPressed { keys.pause = true }
            if g.buttonHome?.isPressed ?? false { keys.pause = true }
            if console.supportsRewind {
                if g.leftTrigger.value > 0.5 { keys.rewind = true }
                if g.rightTrigger.value > 0.5 { keys.fastForward = true }
            }
        }
        return keys
    }

    /// True while any pad holds its east face button. Used to tell a pad's B from the remote's Menu.
    var anyBackButtonHeld: Bool {
        lock.withLock { pads.contains { $0.extendedGamepad?.buttonB.isPressed ?? false } }
    }
}
