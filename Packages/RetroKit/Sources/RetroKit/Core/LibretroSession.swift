import Foundation
import CRetroHost

/// What one controller is doing right now, in libretro's terms.
public struct PadState: Sendable, Equatable {
    /// Bit n is RETRO_DEVICE_ID_JOYPAD_n (B, Y, Select, Start, Up, Down, Left, Right, A, X, L, R, L2, R2, L3, R3).
    public var buttons: UInt32 = 0
    public var leftX: Int16 = 0, leftY: Int16 = 0, rightX: Int16 = 0, rightY: Int16 = 0
    /// Analog triggers, 0...32767.
    public var l2: Int16 = 0, r2: Int16 = 0
    public init() {}

    public enum Button: UInt32, CaseIterable, Sendable, Codable {
        case b = 0, y, select, start, up, down, left, right, a, x, l, r, l2, r2, l3, r3
    }

    public mutating func set(_ button: Button, _ pressed: Bool) {
        if pressed { buttons |= 1 << button.rawValue } else { buttons &= ~(1 << button.rawValue) }
    }

    public func isPressed(_ button: Button) -> Bool { buttons & (1 << button.rawValue) != 0 }
}

public struct CoreOption: Sendable, Equatable, Identifiable {
    public var key: String
    public var label: String
    public var info: String
    public var value: String
    public var defaultValue: String
    public var values: [String]
    public var valueLabels: [String]
    public var id: String { key }
}

public enum CoreError: Error, Equatable {
    case cannotOpen(String)
    case refusedGame(String)
    case state(String)

    public var plainDescription: String {
        switch self {
        case .cannotOpen(let m): return m
        case .refusedGame(let m): return m
        case .state(let m): return m
        }
    }
}

/// One libretro core with one game in it. Not thread-safe: create it, run it and close it on one thread.
public final class LibretroSession {
    /// A software frame as BGRA pixels, or nil pixels for a repeated or hardware-drawn frame.
    public typealias FrameHandler = (_ pixels: UnsafePointer<UInt32>?, _ width: Int, _ height: Int, _ repeated: Bool, _ hardware: Bool) -> Void

    public private(set) var core: OpaquePointer?
    public let audio: OpaquePointer?
    public var pads = [PadState](repeating: PadState(), count: 4)
    public var onFrame: FrameHandler?
    public var onLog: ((Int, String) -> Void)?
    public var onGeometry: (() -> Void)?
    public var onRumble: ((Int, Bool, UInt16) -> Void)?
    /// Hardware rendering hooks, set by the app before `open` when it can provide a context.
    public var hardware: HardwareVideo?

    public private(set) var framesRun = 0
    public private(set) var framesShown = 0
    public private(set) var lastFrameRepeated = false
    private var pixels = [UInt32]()
    private var gameData: Data?
    private var gamePointer: UnsafeMutableRawPointer?

    public struct HardwareVideo {
        public var preferred: UInt32
        public var prepare: (UnsafePointer<retro_hw_render_callback>) -> Bool
        public var framebuffer: () -> UInt
        public var symbol: (UnsafePointer<CChar>) -> retro_proc_address_t?
        public var renderInterface: () -> UnsafeRawPointer?
        public var negotiation: (UnsafeRawPointer?) -> Void
        public init(preferred: UInt32, prepare: @escaping (UnsafePointer<retro_hw_render_callback>) -> Bool,
                    framebuffer: @escaping () -> UInt, symbol: @escaping (UnsafePointer<CChar>) -> retro_proc_address_t?,
                    renderInterface: @escaping () -> UnsafeRawPointer?, negotiation: @escaping (UnsafeRawPointer?) -> Void) {
            self.preferred = preferred
            self.prepare = prepare
            self.framebuffer = framebuffer
            self.symbol = symbol
            self.renderInterface = renderInterface
            self.negotiation = negotiation
        }
    }

    public init(outputSampleRate: Double = 48000) {
        audio = rh_audio_create(outputSampleRate, UInt32(outputSampleRate / 4))
    }

    deinit {
        close()
        rh_audio_destroy(audio)
    }

    /// Loads the core's library. `options` are applied before the game loads; this is where JIT is kept off.
    public func open(library: String, systemDirectory: String, saveDirectory: String, options: [String: String] = [:]) throws {
        var cb = rh_callbacks()
        cb.user = Unmanaged.passUnretained(self).toOpaque()
        cb.video = { user, data, width, height, pitch, format, dupe, hw in
            let me = Unmanaged<LibretroSession>.fromOpaque(user!).takeUnretainedValue()
            me.video(data, Int(width), Int(height), pitch, format, dupe, hw)
        }
        cb.audio = { user, frames, count in
            let me = Unmanaged<LibretroSession>.fromOpaque(user!).takeUnretainedValue()
            rh_audio_push(me.audio, frames, count)
        }
        cb.input = { user, port, device, index, id in
            let me = Unmanaged<LibretroSession>.fromOpaque(user!).takeUnretainedValue()
            return me.input(Int(port), device, index, id)
        }
        cb.log = { user, level, message in
            let me = Unmanaged<LibretroSession>.fromOpaque(user!).takeUnretainedValue()
            if let message { me.onLog?(Int(level), String(cString: message)) }
        }
        cb.av_changed = { user, info in
            let me = Unmanaged<LibretroSession>.fromOpaque(user!).takeUnretainedValue()
            if let info { rh_audio_set_input_rate(me.audio, info.pointee.timing.sample_rate) }
            me.onGeometry?()
        }
        cb.rumble = { user, port, strong, strength in
            let me = Unmanaged<LibretroSession>.fromOpaque(user!).takeUnretainedValue()
            me.onRumble?(Int(port), strong, strength)
        }
        if hardware != nil {
            cb.preferred_hw_context = hardware!.preferred
            cb.hw_prepare = { user, request in
                let me = Unmanaged<LibretroSession>.fromOpaque(user!).takeUnretainedValue()
                guard let request, let hw = me.hardware else { return false }
                return hw.prepare(request)
            }
            cb.hw_framebuffer = { user in
                let me = Unmanaged<LibretroSession>.fromOpaque(user!).takeUnretainedValue()
                return me.hardware?.framebuffer() ?? 0
            }
            cb.hw_symbol = { user, name in
                let me = Unmanaged<LibretroSession>.fromOpaque(user!).takeUnretainedValue()
                guard let name else { return nil }
                return me.hardware?.symbol(name) ?? nil
            }
            cb.hw_interface = { user in
                let me = Unmanaged<LibretroSession>.fromOpaque(user!).takeUnretainedValue()
                return me.hardware?.renderInterface()
            }
            cb.hw_negotiation = { user, iface in
                let me = Unmanaged<LibretroSession>.fromOpaque(user!).takeUnretainedValue()
                me.hardware?.negotiation(iface)
            }
        } else {
            cb.preferred_hw_context = UInt32(RETRO_HW_CONTEXT_NONE.rawValue)
        }
        var error = [CChar](repeating: 0, count: 512)
        guard let opened = rh_open(library, &cb, systemDirectory, saveDirectory, &error, error.count) else {
            throw CoreError.cannotOpen(String(cString: error))
        }
        core = opened
        for (key, value) in options { rh_set_option(opened, key, value) }
    }

    public var name: String { core.map { String(cString: rh_name($0)) } ?? "" }
    public var version: String { core.map { String(cString: rh_version($0)) } ?? "" }
    /// False when the core can only read this kind of game from a file (bsnes), so it needs a copy on local storage.
    public func takesMemory(extension ext: String) -> Bool { core.map { rh_takes_memory($0, ext) } ?? false }
    public var usesHardware: Bool { core.map { rh_uses_hardware($0) } ?? false }

    /// Cartridge games: the bytes stay in memory and are handed straight to the core.
    public func load(data: Data, name: String) throws {
        guard let core else { throw CoreError.cannotOpen("No core is open.") }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: max(data.count, 1), alignment: 16)
        data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), count: data.count)
        gamePointer = buffer
        guard rh_load_memory(core, name, buffer, data.count) else {
            buffer.deallocate()
            gamePointer = nil
            throw CoreError.refusedGame("\(self.name) couldn't start \(name).")
        }
        afterLoad()
    }

    /// Disc games: the core reads the file itself.
    public func load(file: String) throws {
        guard let core else { throw CoreError.cannotOpen("No core is open.") }
        guard rh_load_file(core, file) else {
            throw CoreError.refusedGame("\(name) couldn't start \((file as NSString).lastPathComponent).")
        }
        afterLoad()
    }

    private func afterLoad() {
        var av = retro_system_av_info()
        rh_av_info(core, &av)
        rh_audio_set_input_rate(audio, av.timing.sample_rate)
    }

    public struct AVInfo: Sendable, Equatable {
        public var fps: Double
        public var sampleRate: Double
        public var width: Int, height: Int
        public var maxWidth: Int, maxHeight: Int
        public var aspect: Double
    }

    public var av: AVInfo {
        var info = retro_system_av_info()
        rh_av_info(core, &info)
        let g = info.geometry
        let aspect = g.aspect_ratio > 0 ? Double(g.aspect_ratio) : (g.base_height > 0 ? Double(g.base_width) / Double(g.base_height) : 4.0 / 3.0)
        return AVInfo(fps: info.timing.fps, sampleRate: info.timing.sample_rate, width: Int(g.base_width), height: Int(g.base_height),
                      maxWidth: Int(g.max_width), maxHeight: Int(g.max_height), aspect: aspect)
    }

    /// Runs one emulated frame. `video` and `audio` say whether the frame's output will be used.
    public func run(video: Bool = true, audio: Bool = true, fastForward: Bool = false) {
        guard let core else { return }
        rh_set_output(core, video, audio, fastForward)
        wantVideo = video
        rh_run(core)
        framesRun += 1
    }

    private var wantVideo = true

    private func video(_ data: UnsafeRawPointer?, _ width: Int, _ height: Int, _ pitch: Int, _ format: retro_pixel_format, _ dupe: Bool, _ hw: Bool) {
        lastFrameRepeated = dupe
        guard wantVideo else { return }
        if !dupe { framesShown += 1 }
        guard let data, width > 0, height > 0 else {
            onFrame?(nil, width, height, dupe, hw)
            return
        }
        if pixels.count != width * height { pixels = [UInt32](repeating: 0, count: width * height) }
        pixels.withUnsafeMutableBufferPointer { buffer in
            rh_to_bgra(data, UInt32(width), UInt32(height), pitch, format, buffer.baseAddress, width * 4)
            onFrame?(UnsafePointer(buffer.baseAddress), width, height, false, false)
        }
    }

    private func input(_ port: Int, _ device: UInt32, _ index: UInt32, _ id: UInt32) -> Int16 {
        guard port >= 0, port < pads.count else { return 0 }
        let pad = pads[port]
        switch device & 0xFF {
        case UInt32(RETRO_DEVICE_JOYPAD):
            if id == UInt32(RETRO_DEVICE_ID_JOYPAD_MASK) { return Int16(truncatingIfNeeded: pad.buttons) }
            return id < 16 && (pad.buttons & (1 << id)) != 0 ? 1 : 0
        case UInt32(RETRO_DEVICE_ANALOG):
            if index == UInt32(RETRO_DEVICE_INDEX_ANALOG_LEFT) { return id == UInt32(RETRO_DEVICE_ID_ANALOG_X) ? pad.leftX : pad.leftY }
            if index == UInt32(RETRO_DEVICE_INDEX_ANALOG_RIGHT) { return id == UInt32(RETRO_DEVICE_ID_ANALOG_X) ? pad.rightX : pad.rightY }
            if index == UInt32(RETRO_DEVICE_INDEX_ANALOG_BUTTON) {
                if id == UInt32(RETRO_DEVICE_ID_JOYPAD_L2) { return pad.l2 }
                if id == UInt32(RETRO_DEVICE_ID_JOYPAD_R2) { return pad.r2 }
                return id < 16 && (pad.buttons & (1 << id)) != 0 ? 32767 : 0
            }
            return 0
        default:
            return 0
        }
    }

    public func reset() { rh_reset(core) }

    /// True when the core reads cheat codes at all.
    public var supportsCheats: Bool { core.map { rh_supports_cheats($0) } ?? false }

    /// Hands the core every switched-on cheat, replacing whatever it had. Each code goes in whole; the core
    /// decides what it understands (Game Genie, Action Replay, GameShark, raw address:value).
    public func applyCheats(_ cheats: [Cheat]) {
        guard let core else { return }
        rh_cheats_clear(core)
        var index: UInt32 = 0
        for cheat in cheats where cheat.enabled {
            let code = cheat.code.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else { continue }
            _ = rh_cheat_set(core, index, true, code)
            index += 1
        }
    }

    public func saveState() throws -> Data {
        guard let core else { throw CoreError.state("No game is running.") }
        let size = rh_state_size(core)
        guard size > 0 else { throw CoreError.state("\(name) can't save states for this game.") }
        var data = Data(count: size)
        let ok = data.withUnsafeMutableBytes { rh_save_state(core, $0.baseAddress, size) }
        guard ok else { throw CoreError.state("\(name) couldn't save the state.") }
        return data
    }

    public func loadState(_ data: Data) throws {
        guard let core else { throw CoreError.state("No game is running.") }
        let ok = data.withUnsafeBytes { rh_load_state(core, $0.baseAddress, data.count) }
        guard ok else { throw CoreError.state("This save state doesn't fit this game or this version of \(name).") }
    }

    public var stateSize: Int { rh_state_size(core) }

    /// Battery save (or memory card) as the core currently holds it.
    public func saveRAM() -> Data? {
        var size = 0
        guard let pointer = rh_memory(core, UInt32(RETRO_MEMORY_SAVE_RAM), &size), size > 0 else { return nil }
        return Data(bytes: pointer, count: size)
    }

    /// Puts a battery save back. Call after `load` and before the first frame.
    @discardableResult
    public func restoreSaveRAM(_ data: Data) -> Bool {
        var size = 0
        guard let pointer = rh_memory(core, UInt32(RETRO_MEMORY_SAVE_RAM), &size), size > 0 else { return false }
        data.prefix(size).withUnsafeBytes { pointer.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        return true
    }

    public var options: [CoreOption] {
        guard let core else { return [] }
        var out: [CoreOption] = []
        for i in 0..<rh_option_count(core) {
            var o = rh_option()
            guard rh_get_option(core, i, &o), let key = o.key, let value = o.value else { continue }
            var values: [String] = [], labels: [String] = []
            for v in 0..<Int(o.value_count) {
                if let p = o.values?[v] { values.append(String(cString: p)) }
                if let p = o.value_labels?[v] { labels.append(String(cString: p)) }
            }
            out.append(CoreOption(key: String(cString: key), label: o.label.map { String(cString: $0) } ?? "",
                                  info: o.info.map { String(cString: $0) } ?? "", value: String(cString: value),
                                  defaultValue: o.default_value.map { String(cString: $0) } ?? "", values: values, valueLabels: labels))
        }
        return out
    }

    public func setOption(_ key: String, _ value: String) { rh_set_option(core, key, value) }

    public var diskCount: Int { Int(rh_disk_count(core)) }
    public var diskIndex: Int { Int(rh_disk_index(core)) }
    public func changeDisk(to index: Int) -> Bool { rh_disk_change(core, UInt32(index)) }

    public func hardwareContextReady() { rh_hw_context_ready(core) }
    public func hardwareContextLost() { rh_hw_context_lost(core) }
    public var hardwareRequest: retro_hw_render_callback? { rh_hw_request(core)?.pointee }

    public func close() {
        guard let core else { return }
        rh_close(core)
        self.core = nil
        gamePointer?.deallocate()
        gamePointer = nil
    }
}

/// Rewind for the consoles whose states are small. Takes a state every few frames and steps back through them.
public final class RewindBuffer {
    private let handle: OpaquePointer?
    public let stateSize: Int

    public init?(stateSize: Int, budgetBytes: Int = 64 << 20) {
        guard stateSize > 0, let h = rh_rewind_create(stateSize, budgetBytes) else { return nil }
        handle = h
        self.stateSize = stateSize
    }

    deinit { rh_rewind_destroy(handle) }

    public var count: Int { Int(rh_rewind_count(handle)) }
    public func clear() { rh_rewind_clear(handle) }

    public func push(_ state: Data) {
        guard state.count == stateSize else { return }
        state.withUnsafeBytes { rh_rewind_push(handle, $0.baseAddress) }
    }

    public func pop() -> Data? {
        var out = Data(count: stateSize)
        let ok = out.withUnsafeMutableBytes { rh_rewind_pop(handle, $0.baseAddress) }
        return ok ? out : nil
    }
}
