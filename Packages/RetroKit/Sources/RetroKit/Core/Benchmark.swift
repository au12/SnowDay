import Foundation

/// Collects what the speed test reports. Speed and frame rate are counted separately on purpose: a game can
/// run at 100% speed while showing only half its frames.
public struct SpeedMeter: Sendable {
    /// Emulated frames per second the console itself produces (59.94, 60.1, 50 and so on).
    public let nativeFPS: Double
    public private(set) var started: Double?
    public private(set) var lastTick: Double?
    public private(set) var emulatedFrames = 0
    public private(set) var shownFrames = 0
    public private(set) var frameTimes: [Float] = []
    public private(set) var coreTimes: [Float] = []
    public private(set) var peakMemory: UInt64 = 0
    public private(set) var thermal: [String: Double] = [:]
    private var lastThermal: (String, Double)?

    public init(nativeFPS: Double) { self.nativeFPS = nativeFPS > 1 ? nativeFPS : 60 }

    /// Call once per emulated frame. `shown` is false when the core repeated the previous picture.
    /// `coreSeconds` is how long the core took to produce the frame.
    public mutating func tick(at time: Double, shown: Bool, coreSeconds: Double) {
        if started == nil { started = time }
        if let last = lastTick, time > last { frameTimes.append(Float(time - last)) }
        lastTick = time
        emulatedFrames += 1
        if shown { shownFrames += 1 }
        coreTimes.append(Float(coreSeconds))
    }

    public mutating func note(memory: UInt64) { peakMemory = max(peakMemory, memory) }

    /// Call whenever the heat state is read. Time is credited to the state that held since the last call.
    public mutating func note(thermal state: String, at time: Double) {
        if let (previous, since) = lastThermal { thermal[previous, default: 0] += max(0, time - since) }
        lastThermal = (state, time)
    }

    public var seconds: Double { max(0, (lastTick ?? 0) - (started ?? 0)) }

    public func summary(game: String, console: Console, core: String, renderer: String, notes: [String] = []) -> BenchmarkResult {
        let s = seconds
        let sorted = frameTimes.sorted()
        // The slowest 1% of frames: their average time, turned back into frames per second.
        let worstCount = max(1, sorted.count / 100)
        let worst = sorted.suffix(worstCount)
        let worstAverage = worst.isEmpty ? 0 : Double(worst.reduce(0, +)) / Double(worst.count)
        let coreAverage = coreTimes.isEmpty ? 0 : Double(coreTimes.reduce(0, +)) / Double(coreTimes.count)
        let hottest = ["critical", "serious", "fair", "nominal"].first { (thermal[$0] ?? 0) > 0 } ?? (lastThermal?.0 ?? "unknown")
        return BenchmarkResult(
            game: game, console: console.rawValue, core: core, renderer: renderer, seconds: s,
            speedPercent: s > 0 ? Double(emulatedFrames) / s / nativeFPS * 100 : 0,
            shownFPS: s > 0 ? Double(shownFrames) / s : 0,
            nativeFPS: nativeFPS,
            slowest1PercentFPS: worstAverage > 0 ? 1 / worstAverage : 0,
            headroomPercent: coreAverage > 0 ? (1 / nativeFPS) / coreAverage * 100 : 0,
            peakMemoryMB: Double(peakMemory) / 1_048_576,
            hottest: hottest, thermalSeconds: thermal, notes: notes)
    }
}

public struct BenchmarkResult: Codable, Sendable, Equatable {
    public var game: String
    public var console: String
    public var core: String
    public var renderer: String
    public var seconds: Double
    /// Emulated time against real time. 100 is full speed.
    public var speedPercent: Double
    /// Distinct pictures shown per second.
    public var shownFPS: Double
    public var nativeFPS: Double
    public var slowest1PercentFPS: Double
    /// How fast the core could go if nothing held it back, from the time it spends per frame. Over 100 means
    /// there is room to spare; under 100 means it can't keep up.
    public var headroomPercent: Double
    public var peakMemoryMB: Double
    public var hottest: String
    public var thermalSeconds: [String: Double]
    public var notes: [String]

    /// Full speed for the purposes of the phase gates: speed within 1% of full, and the slowest 1% of frames
    /// no worse than about four fifths of the native rate.
    public var holdsFullSpeed: Bool {
        speedPercent >= 99 && slowest1PercentFPS >= nativeFPS * 0.8
    }
}

public struct BenchmarkReport: Codable, Sendable {
    public var app: String
    public var device: String
    public var system: String
    public var created: Date
    public var results: [BenchmarkResult]

    public init(app: String, device: String, system: String, created: Date = Date(), results: [BenchmarkResult] = []) {
        self.app = app
        self.device = device
        self.system = system
        self.created = created
        self.results = results
    }

    /// One plain-text file that can be read on the share or sent back as it is.
    public func text() -> String {
        var out = "\(app) speed report\n\(device), \(system)\n\(ISO8601DateFormatter().string(from: created))\n\n"
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? String(s.prefix(n)) : s + String(repeating: " ", count: n - s.count) }
        out += pad("Game", 34) + pad("Console", 9) + pad("Core / renderer", 30) + pad("Min", 6) + pad("Speed", 8) + pad("FPS", 7) + pad("1% low", 8) + pad("Room", 7) + pad("Mem MB", 8) + "Heat\n"
        for r in results {
            out += pad(r.game, 33) + " " + pad(r.console, 9) + pad("\(r.core) / \(r.renderer)", 29) + " "
            out += pad(String(format: "%.1f", r.seconds / 60), 6) + pad(String(format: "%.0f%%", r.speedPercent), 8)
            out += pad(String(format: "%.1f", r.shownFPS), 7) + pad(String(format: "%.1f", r.slowest1PercentFPS), 8)
            out += pad(String(format: "%.0f%%", r.headroomPercent), 7) + pad(String(format: "%.0f", r.peakMemoryMB), 8)
            out += r.hottest + (r.holdsFullSpeed ? "" : "   below full speed") + "\n"
            for note in r.notes { out += "    " + note + "\n" }
        }
        let gc = results.filter { $0.console == Console.gamecube.rawValue }
        if !gc.isEmpty {
            let games = Dictionary(grouping: gc, by: { $0.game })
            let passing = games.filter { $0.value.contains { $0.holdsFullSpeed && $0.seconds >= 240 } }.count
            out += "\nGameCube: \(passing) of \(games.count) games held full speed for four minutes or more.\n"
        }
        out += "\nSpeed is emulated time against real time. FPS is distinct pictures per second. Room is how fast the core\ncould run with nothing holding it back: under 100% means it can't keep up.\n"
        return out
    }
}
