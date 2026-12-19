import XCTest
import CRetroHost
@testable import RetroKit

/// A tiny NES program written for these tests: it sets the backdrop to light blue, writes 0x5A to the first
/// byte of battery RAM and then loops. Nothing here is anyone else's game.
func tinyNESROM() -> Data {
    var code: [UInt8] = [
        0x78, 0xD8, 0xA2, 0xFF, 0x9A,             // SEI, CLD, LDX #$FF, TXS
        0x2C, 0x02, 0x20,                         // BIT $2002
        0x2C, 0x02, 0x20, 0x10, 0xFB,             // wait for vblank
        0x2C, 0x02, 0x20, 0x10, 0xFB,             // and again
        0xA9, 0x3F, 0x8D, 0x06, 0x20,             // PPU address $3F00
        0xA9, 0x00, 0x8D, 0x06, 0x20,
        0xA9, 0x21, 0x8D, 0x07, 0x20,             // backdrop colour $21
        0xA9, 0x00, 0x8D, 0x06, 0x20, 0x8D, 0x06, 0x20,
        0xA9, 0x5A, 0x8D, 0x00, 0x60,             // battery RAM $6000 = $5A
    ]
    let loop = 0xC000 + code.count
    code += [0x4C, UInt8(loop & 0xFF), UInt8(loop >> 8)]
    var prg = [UInt8](repeating: 0xEA, count: 16384)
    prg.replaceSubrange(0..<code.count, with: code)
    prg[0x3FFA] = UInt8(loop & 0xFF); prg[0x3FFB] = UInt8(loop >> 8)
    prg[0x3FFC] = 0x00; prg[0x3FFD] = 0xC0
    prg[0x3FFE] = UInt8(loop & 0xFF); prg[0x3FFF] = UInt8(loop >> 8)
    let header: [UInt8] = [0x4E, 0x45, 0x53, 0x1A, 1, 0, 0x02, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    return Data(header + prg)
}

final class CoreHostTests: XCTestCase {
    func corePath(_ name: String) throws -> String {
        guard let dir = ProcessInfo.processInfo.environment["LIBRETRO_CORES_DIR"] else { throw XCTSkip("no cores (set LIBRETRO_CORES_DIR)") }
        for ext in ["so", "dylib"] {
            let path = "\(dir)/\(name)_libretro.\(ext)"
            if FileManager.default.fileExists(atPath: path) { return path }
        }
        throw XCTSkip("\(name) core not found in \(dir)")
    }

    func testMesenRunsATinyGameFromMemory() throws {
        let session = LibretroSession()
        let dirs = tempDir("core")
        var logs: [String] = []
        session.onLog = { _, line in logs.append(line) }
        try session.open(library: try corePath("mesen"), systemDirectory: dirs.path, saveDirectory: dirs.path)
        XCTAssertEqual(session.name, "Mesen")
        XCTAssertTrue(session.takesMemory(extension: "nes"), "NES games load from memory")
        XCTAssertGreaterThan(session.options.count, 3)
        var frames = 0
        var size = (0, 0)
        var centre: UInt32 = 0
        session.onFrame = { pixels, width, height, repeated, hardware in
            frames += 1
            size = (width, height)
            if let pixels { centre = pixels[(height / 2) * width + width / 2] }
        }
        try session.load(data: tinyNESROM(), name: "tiny.nes")
        XCTAssertEqual(session.av.fps, 60.1, accuracy: 0.2)
        XCTAssertGreaterThan(session.av.sampleRate, 30000)
        for _ in 0..<20 { session.run() }
        XCTAssertEqual(frames, 20)
        XCTAssertEqual(size.0, 256)
        XCTAssertTrue(size.1 == 240 || size.1 == 224, "\(size)")
        let blue = centre & 0xFF, red = (centre >> 16) & 0xFF
        XCTAssertGreaterThan(blue, red, String(format: "backdrop should be light blue, got %08X", centre))
        XCTAssertEqual(centre >> 24, 0xFF, "alpha is filled in")
        XCTAssertEqual(session.saveRAM()?.first, 0x5A, "the game's battery save is visible to the app")
        XCTAssertGreaterThan(rh_audio_queued(session.audio), 1000, "sound was produced and resampled")

        // Save state, change something, load it back.
        let state = try session.saveState()
        XCTAssertGreaterThan(state.count, 1000)
        XCTAssertTrue(session.restoreSaveRAM(Data([0x11, 0x22])))
        XCTAssertEqual(session.saveRAM()?.first, 0x11)
        for _ in 0..<5 { session.run() }
        try session.loadState(state)
        XCTAssertEqual(session.saveRAM()?.first, 0x5A, "loading the state brought the battery RAM back")
        XCTAssertThrowsError(try session.loadState(Data([1, 2, 3])))

        // Run-ahead style frame: no picture wanted, none delivered.
        let before = frames
        session.run(video: false, audio: false)
        XCTAssertEqual(frames, before)

        // Options can be changed while running.
        if let option = session.options.first(where: { $0.values.count > 1 }) {
            let other = option.values.first { $0 != option.value }!
            session.setOption(option.key, other)
            XCTAssertEqual(session.options.first { $0.key == option.key }?.value, other)
            session.setOption(option.key, "definitely not a value")
            XCTAssertEqual(session.options.first { $0.key == option.key }?.value, other)
        }
        session.run()
        session.close()

        // A second core can be opened once the first is closed, and only then.
        let again = LibretroSession()
        try again.open(library: try corePath("mesen"), systemDirectory: dirs.path, saveDirectory: dirs.path)
        let third = LibretroSession()
        XCTAssertThrowsError(try third.open(library: try corePath("mesen"), systemDirectory: dirs.path, saveDirectory: dirs.path))
        XCTAssertThrowsError(try again.load(data: Data([1, 2, 3, 4]), name: "broken.nes"))
        again.close()
    }

    func testEveryCartridgeCoreLoadsAndReportsItself() throws {
        let dirs = tempDir("cores")
        // bsnes is the exception: it only reads a game from a file, so Super NES games need a small local copy.
        for (name, expected, ext, memory) in [("mesen", "Mesen", "nes", true), ("sameboy", "SameBoy", "gbc", true),
                                              ("mgba", "mGBA", "gba", true), ("bsnes", "bsnes", "sfc", false)] {
            let session = LibretroSession()
            try session.open(library: try corePath(name), systemDirectory: dirs.path, saveDirectory: dirs.path)
            XCTAssertEqual(session.name, expected)
            XCTAssertEqual(session.takesMemory(extension: ext), memory, "\(name) loading .\(ext) from memory")
            XCTAssertFalse(session.version.isEmpty)
            session.close()
        }
        let missing = LibretroSession()
        XCTAssertThrowsError(try missing.open(library: "/nonexistent/core.so", systemDirectory: dirs.path, saveDirectory: dirs.path))
    }

    func testRewindStepsBackThroughStates() {
        let size = 64 * 1024
        var state = [UInt8](randomData(size, seed: 1))
        let rewind = RewindBuffer(stateSize: size, budgetBytes: 2 << 20)!
        var history: [Data] = []
        for frame in 0..<300 {
            // A few bytes change every frame, as in a real game.
            for k in 0..<12 { state[(frame * 7919 + k * 131) % size] = UInt8(truncatingIfNeeded: frame &+ k) }
            if frame % 97 == 0 { for k in 2000..<2600 { state[k] = UInt8(truncatingIfNeeded: frame + k) } }
            let snapshot = Data(state)
            rewind.push(snapshot)
            history.append(snapshot)
        }
        XCTAssertEqual(rewind.count, 299, "300 states of 64 KB fit in 2 MB because only the differences are kept")
        for back in 1...299 {
            let got = rewind.pop()
            XCTAssertEqual(got, history[299 - back], "state \(back) steps back")
            if got != history[299 - back] { return }
        }
        XCTAssertNil(rewind.pop(), "nothing older is left")
        // With a tight budget the oldest states are dropped, never the newest.
        let small = RewindBuffer(stateSize: size, budgetBytes: 40 * 1024)!
        for i in 0..<50 { small.push(randomData(size, seed: UInt64(i))) }
        XCTAssertLessThan(small.count, 3)
    }

    func testAudioQueueResamplesAndHoldsItsLevel() {
        let audio = rh_audio_create(48000, 8192)
        rh_audio_set_input_rate(audio, 32040)          // the Super NES rate
        var phase = 0.0
        var pulled = 0
        var out = [Float](repeating: 0, count: 800 * 2)
        var peak: Float = 0
        for frame in 0..<600 {
            var block = [Int16](repeating: 0, count: 534 * 2)
            for i in 0..<534 {
                let v = Int16(sin(phase) * 12000)
                block[i * 2] = v; block[i * 2 + 1] = v
                phase += 2 * .pi * 440 / 32040
            }
            rh_audio_push(audio, block, 534)
            if frame >= 5 {                             // the device drains 800 frames per 60 Hz tick
                pulled += Int(rh_audio_pull(audio, &out, 800))
                peak = max(peak, out.map { abs($0) }.max() ?? 0)
            }
        }
        let queued = Int(rh_audio_queued(audio))
        XCTAssertGreaterThan(pulled, 440_000)
        XCTAssertGreaterThan(queued, 800, "the queue didn't run dry")
        XCTAssertLessThan(queued, 7500, "and didn't pile up")
        XCTAssertEqual(peak, 12000.0 / 32768.0, accuracy: 0.02)
        XCTAssertLessThan(rh_audio_underruns(audio), 3)
        rh_audio_destroy(audio)
    }

    func testPixelFormats() {
        var out = [UInt32](repeating: 0, count: 2)
        let rgb565: [UInt16] = [0xF800, 0x07E0]
        rh_to_bgra(rgb565, 2, 1, 4, RETRO_PIXEL_FORMAT_RGB565, &out, 8)
        XCTAssertEqual(out, [0xFFFF0000, 0xFF00FF00])
        let rgb555: [UInt16] = [0x7C00, 0x001F]
        rh_to_bgra(rgb555, 2, 1, 4, RETRO_PIXEL_FORMAT_0RGB1555, &out, 8)
        XCTAssertEqual(out, [0xFFFF0000, 0xFF0000FF])
        let xrgb: [UInt32] = [0x00123456, 0x00FFFFFF]
        rh_to_bgra(xrgb, 2, 1, 8, RETRO_PIXEL_FORMAT_XRGB8888, &out, 8)
        XCTAssertEqual(out, [0xFF123456, 0xFFFFFFFF])
    }
}
