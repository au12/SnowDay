// Snow Day: runs one game. Owns the emulation thread, the picture, the sound, and the game's saves.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import SwiftUI
import QuartzCore
import Metal
import RetroKit
import CRetroHost
import UIKit

/// A value shared between a task and the thread waiting for it.
final class Ref<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

final class GameRunner: ObservableObject, Identifiable {
    let id = UUID()
    let game: GameFile
    let core: CoreDescriptor
    let rendererChoice: CoreDescriptor.Renderer
    private let prepared: PreparedGame
    private weak var model: AppModel?
    private let resume: Bool
    private let vault: SaveVault
    private let sessions: SessionStore
    private let keep: KeepPolicy

    // Shown by the interface. Changed on the main thread only.
    @Published var paused = false
    @Published var failure: String?
    @Published var readout = ""
    @Published var showReadout: Bool
    @Published var fastForward = false
    @Published var filter: PictureFilter
    @Published var message: String?
    @Published var slots: [Int: Date] = [:]
    @Published var options: [CoreOption] = []
    @Published var diskCount = 0
    @Published var diskIndex = 0
    @Published var finished = false
    /// Frames run ahead and thrown away each frame, to take the game's own input lag out (2D consoles only).
    @Published var runAhead = 0
    @Published var cheats: [Cheat] = []
    @Published var supportsCheats = false

    // Emulation thread state.
    private var thread: Thread?
    private let tick = DispatchSemaphore(value: 0)
    private var link: CADisplayLink?
    private let lock = NSLock()
    private var commands: [(GameRunner) -> Void] = []
    private var stopping = false
    private var pausedFlag = false
    private var fastFlag = false
    private var session: LibretroSession?
    private var renderer: Renderer?
    private var gl: GLVideo?
    private var audio: AudioOutput?
    private var layer: CAMetalLayer?
    private var rewind: RewindBuffer?
    private var meter = SpeedMeter(nativeFPS: 60)
    private var sessionRecord: SessionStore.Session
    private var lastBattery: UInt32 = 0
    private var fileStamps: [String: (Int64, Date)] = [:]
    private var frameCounter = 0
    private var pace = 0.0
    private var playedSeconds = 0.0
    private var lastStart = Date()
    private var hardwareFlip = false
    private var pauseHeld = false
    private var suspendedAt: Date?
    private var displayFPS = 60.0
    private var vsyncs = 0
    private var refreshRate = 60.0
    private let savedOptions: [String: String]
    private var runAheadFlag = 0
    static let runAheadKey = "snowday.runahead"

    static let slotCount = 4

    @MainActor
    init(game: GameFile, core: CoreDescriptor, renderer: CoreDescriptor.Renderer, prepared: PreparedGame, model: AppModel, resume: Bool) {
        self.game = game
        self.core = core
        self.rendererChoice = renderer
        self.prepared = prepared
        self.model = model
        self.resume = resume
        self.vault = model.vault
        self.sessions = model.sessions
        self.keep = model.settings.keep
        self.sessionRecord = prepared.session
        self.showReadout = model.settings.showSpeed
        let record = model.library.record(game.id)
        // Snow Day's own per-game choices live beside the core's options but never reach the core.
        self.savedOptions = record.options.filter { !$0.key.hasPrefix("snowday.") }
        self.filter = record.filter.flatMap { PictureFilter(rawValue: $0) } ?? (game.console.isHandheld && model.settings.filter == .crt ? .lcd : model.settings.filter)
        if game.console.supportsRewind {
            let ahead = min(max(record.options[GameRunner.runAheadKey].flatMap(Int.init) ?? model.settings.runAhead, 0), 2)
            self.runAhead = ahead
            self.runAheadFlag = ahead
        }
    }

    private var saveFolder: String { game.saveFolder }
    private var batteryKey: SaveKey { SaveKey(folder: saveFolder, name: "battery.srm") }
    private func stateKey(_ slot: Int) -> SaveKey { SaveKey(folder: saveFolder, name: slot == 0 ? "auto.state" : "slot\(slot).state") }
    private var cheatKey: SaveKey { SaveKey(folder: saveFolder, name: Cheat.fileName) }
    private func thumbKey(_ slot: Int) -> SaveKey { SaveKey(folder: saveFolder, name: slot == 0 ? "auto.png" : "slot\(slot).png") }

    // MARK: Starting and stopping (main thread)

    @MainActor
    func start(layer: CAMetalLayer) {
        guard thread == nil else { return }
        self.layer = layer
        displayFPS = Double(max(UIScreen.main.maximumFramesPerSecond, 30))
        refreshRate = displayFPS
        let link = CADisplayLink(target: self, selector: #selector(vsync(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        let t = Thread { [weak self] in self?.run() }
        t.name = "Snow Day emulation"
        t.qualityOfService = .userInteractive
        t.stackSize = 8 << 20
        thread = t
        t.start()
        Task { await refreshSlots() }
    }

    /// Counts real screen refreshes, apart from other wake-ups, and measures how often they come.
    @objc private func vsync(_ link: CADisplayLink) {
        let interval = link.targetTimestamp - link.timestamp
        lock.withLock {
            vsyncs += 1
            if interval > 0.002, interval < 0.1 { refreshRate = refreshRate * 0.95 + (1 / interval) * 0.05 }
        }
        tick.signal()
    }

    /// Run something on the emulation thread before the next frame.
    private func perform(_ block: @escaping (GameRunner) -> Void) {
        lock.withLock { commands.append(block) }
        tick.signal()
    }

    @MainActor
    func setPaused(_ value: Bool) {
        paused = value
        lock.withLock { pausedFlag = value }
        audio?.setPaused(value)
        if value {
            perform { $0.syncSaves() }
            Task { await vault.flush() }
        } else {
            lastStart = Date()
        }
    }

    func toggleFastForward() {
        fastForward.toggle()
        lock.withLock { fastFlag = fastForward }
    }

    @MainActor
    func setFilter(_ value: PictureFilter) {
        filter = value
        perform { $0.renderer?.filter = value }
        model?.library.records[game.id, default: GameRecord()].filter = value.rawValue
    }

    func reset() { perform { $0.session?.reset() } }

    /// Replaces the game's cheats: kept with its saves on the share, and handed to the core before the next frame.
    @MainActor
    func setCheats(_ list: [Cheat]) {
        cheats = list
        let vault = self.vault, key = cheatKey
        Task { await vault.record(key, data: Cheat.encode(list)) }
        perform { $0.session?.applyCheats(list) }
    }

    /// Off, one frame, two frames, then off again.
    @MainActor
    func cycleRunAhead() {
        guard game.console.supportsRewind else { return }
        runAhead = (runAhead + 1) % 3
        let value = runAhead
        lock.withLock { runAheadFlag = value }
        model?.library.records[game.id, default: GameRecord()].options[GameRunner.runAheadKey] = String(value)
    }

    @MainActor
    func setOption(_ key: String, _ value: String) {
        perform { runner in
            runner.session?.setOption(key, value)
            let list = runner.session?.options ?? []
            DispatchQueue.main.async { runner.options = list }
        }
        model?.library.records[game.id, default: GameRecord()].options[key] = value
    }

    func changeDisk(to index: Int) {
        perform { runner in
            let ok = runner.session?.changeDisk(to: index) ?? false
            DispatchQueue.main.async {
                runner.diskIndex = index
                runner.message = ok ? "Disc \(index + 1) is in." : "The disc couldn't be changed."
            }
        }
    }

    func saveState(slot: Int) {
        perform { runner in
            guard let session = runner.session else { return }
            do {
                let data = try session.saveState()
                let thumb = runner.renderer?.thumbnail()
                let vault = runner.vault
                let key = runner.stateKey(slot), thumbKey = runner.thumbKey(slot)
                Task {
                    await vault.record(key, data: data)
                    if let thumb { await vault.record(thumbKey, data: thumb) }
                    await runner.refreshSlots()
                }
                DispatchQueue.main.async { runner.message = slot == 0 ? nil : "Saved to slot \(slot)." }
            } catch {
                let text = (error as? CoreError)?.plainDescription ?? "The state couldn't be saved."
                DispatchQueue.main.async { runner.message = text }
            }
        }
    }

    func loadState(slot: Int) {
        Task {
            do {
                guard let restored = try await vault.restore(stateKey(slot)) else {
                    await MainActor.run { self.message = "Slot \(slot) is empty." }
                    return
                }
                perform { runner in
                    do {
                        try runner.session?.loadState(restored.data)
                        runner.rewind?.clear()
                        DispatchQueue.main.async { runner.message = "Loaded slot \(slot)." }
                    } catch {
                        let text = (error as? CoreError)?.plainDescription ?? "The state couldn't be loaded."
                        DispatchQueue.main.async { runner.message = text }
                    }
                }
            } catch {
                await MainActor.run { self.message = "The server is away, so that state can't be loaded right now." }
            }
        }
    }

    func thumbnail(slot: Int) async -> Data? {
        (try? await vault.restore(thumbKey(slot)))?.data
    }

    @MainActor
    func refreshSlots() async {
        let names = Set(await vault.names(in: saveFolder))
        var found: [Int: Date] = [:]
        for slot in 1...GameRunner.slotCount where names.contains("slot\(slot).state") { found[slot] = Date() }
        slots = found
    }

    /// Home was pressed. Save a state at once and push everything to the share; tvOS may never call us again.
    func suspend() {
        guard suspendedAt == nil, !finished else { return }
        suspendedAt = Date()
        sessions.suspend(&sessionRecord)
        lock.withLock { pausedFlag = true }
        audio?.setPaused(true)
        saveState(slot: 0)
        perform { $0.syncSaves() }
        let vault = self.vault
        let model = self.model
        Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            await vault.flush()
            await model?.flushLog()
        }
    }

    /// Back from Home. False means the session sat too long and was deleted: quit and reopen from the saved state.
    func comeBack() -> Bool {
        guard suspendedAt != nil else { return true }
        suspendedAt = nil
        guard sessions.resume(&sessionRecord) else { return false }
        if !paused {
            lock.withLock { pausedFlag = false }
            audio?.setPaused(false)
        }
        lastStart = Date()
        return true
    }

    /// Quit: back up the saves, then delete the session folder.
    func quit(saveResumeState: Bool = true) {
        guard !stopping else { return }
        if saveResumeState { saveState(slot: 0) }
        lock.withLock { stopping = true }
        tick.signal()
    }

    // MARK: Emulation thread

    private func fail(_ text: String) {
        log("Game failed: \(text)")
        DispatchQueue.main.async { self.failure = text }
    }

    private func run() {
        guard let layer, let renderer = Renderer(layer: layer) else { fail("This Apple TV's graphics couldn't be set up."); cleanUp(); return }
        self.renderer = renderer
        renderer.filter = filter
        renderer.aspect = game.console.aspect
        guard core.engine == .libretro else {
            fail("GameCube support isn't in this build yet.")
            cleanUp()
            return
        }
        let output = AudioOutput()
        audio = output
        let session = LibretroSession(outputSampleRate: output.sampleRate)
        self.session = session
        session.onLog = { level, line in if level >= 1 { log("[\(self.core.id)] \(line)") } }
        session.onFrame = { [weak self] pixels, width, height, repeated, hardware in
            guard let self, let renderer = self.renderer else { return }
            if let pixels {
                renderer.upload(pixels, width: width, height: height)
            } else if hardware, let gl = self.gl, let texture = gl.metalTexture {
                gl.finishFrame()
                renderer.show(external: texture, flipped: self.hardwareFlip, usedWidth: width, usedHeight: height)
            }
        }
        if rendererChoice.video == .gles {
            session.hardware = LibretroSession.HardwareVideo(
                preferred: UInt32(RETRO_HW_CONTEXT_OPENGLES3.rawValue),
                prepare: { [weak self] request in
                    guard let self else { return false }
                    let type = request.pointee.context_type
                    guard type == RETRO_HW_CONTEXT_OPENGLES3 || type == RETRO_HW_CONTEXT_OPENGLES_VERSION || type == RETRO_HW_CONTEXT_OPENGLES2 else {
                        log("The core asked for a graphics context this build doesn't provide (\(type.rawValue)).")
                        return false
                    }
                    guard let gl = GLVideo(device: renderer.device, depth: request.pointee.depth, stencil: request.pointee.stencil) else { return false }
                    gl.makeCurrent()
                    self.gl = gl
                    self.hardwareFlip = request.pointee.bottom_left_origin
                    return true
                },
                framebuffer: { [weak self] in self?.gl?.framebuffer ?? 0 },
                symbol: { name in unsafeBitCast(GLVideo.symbol(name), to: retro_proc_address_t?.self) },
                renderInterface: { nil },
                negotiation: { _ in })
        }
        var options = core.baseOptions
        for (key, value) in rendererChoice.options { options[key] = value }
        for (key, value) in savedOptions { options[key] = value }
        guard let libraryPath = GameRunner.libraryPath(for: core.framework) else {
            fail("The \(core.name) emulator isn't in this build of Snow Day.")
            cleanUp()
            return
        }
        do {
            try session.open(library: libraryPath, systemDirectory: prepared.systemDirectory.path, saveDirectory: prepared.saveDirectory.path, options: options)
            switch prepared.media {
            case .memory(let data, let name):
                if session.takesMemory(extension: SharePath.ext(name)) {
                    try session.load(data: data, name: name)
                } else {
                    let file = prepared.session.folder.appendingPathComponent(name)
                    try data.write(to: file)
                    try session.load(file: file.path)
                }
            case .file(let url):
                try session.load(file: url.path)
            }
        } catch {
            fail((error as? CoreError)?.plainDescription ?? "\(game.title) couldn't be started.")
            cleanUp()
            return
        }
        let av = session.av
        log("Started \(game.title) on \(session.name) \(session.version), \(rendererChoice.name): \(av.width)x\(av.height) at \(String(format: "%.2f", av.fps)) fps.")
        if session.usesHardware, let gl {
            gl.makeCurrent()
            let w = max(av.maxWidth, av.width), h = max(av.maxHeight, av.height)
            guard gl.resize(width: w, height: h) else { fail("The 3D picture couldn't be set up."); cleanUp(); return }
            session.hardwareContextReady()
        }
        if av.aspect > 0.5, av.aspect < 3 { renderer.aspect = av.aspect }
        // A console within 2% of the screen's rate follows the screen exactly; the sound bends to match. Otherwise
        // frames are owed in proportion to the screen refreshes that actually happened, measured as they come.
        // The meter always measures against the console's own rate, so the report's speed is the honest one.
        meter = SpeedMeter(nativeFPS: av.fps)

        // Bring the saves back before the first frame.
        let vault = self.vault
        let batteryKey = self.batteryKey
        let autoKey = stateKey(0)
        let battery = Ref<Data?>(nil)
        let cheatRef = Ref<Data?>(nil)
        let cheatKey = self.cheatKey
        let autoStateRef = Ref<Data?>(nil)
        let blocked = Ref<String?>(nil)
        let wait = DispatchSemaphore(value: 0)
        let wantResume = resume
        Task {
            do {
                battery.value = try await vault.restore(batteryKey)?.data
                cheatRef.value = try? await vault.restore(cheatKey)?.data
                if wantResume { autoStateRef.value = try await vault.restore(autoKey)?.data }
            } catch {
                blocked.value = "The server is away, so your save for this game can't be loaded. Try again when it's back, so nothing gets overwritten."
            }
            wait.signal()
        }
        wait.wait()
        if let text = blocked.value { fail(text); cleanUp(); return }
        if let data = battery.value { session.restoreSaveRAM(data) }
        let autoState = autoStateRef.value
        lastBattery = session.saveRAM().map { CRC32.checksum($0) } ?? 0
        snapshotFiles(record: false)
        if game.console.supportsRewind, session.stateSize > 0 { rewind = RewindBuffer(stateSize: session.stateSize) }
        if let autoState {
            session.run(video: false, audio: false)
            if (try? session.loadState(autoState)) != nil { log("Resumed from the last state.") }
        }
        let cheatList = cheatRef.value.map(Cheat.decode) ?? []
        let canCheat = session.supportsCheats
        if canCheat, !cheatList.isEmpty { session.applyCheats(cheatList) }
        let optionList = session.options
        let disks = session.diskCount
        DispatchQueue.main.async {
            self.options = optionList
            self.cheats = cheatList
            self.supportsCheats = canCheat
            self.diskCount = disks
        }
        output.start(queue: session.audio)
        lastStart = Date()

        let console = game.console
        while true {
            _ = tick.wait(timeout: .now() + 0.05)
            let (stop, isPaused, fast, pending, ticks, rate, ahead): (Bool, Bool, Bool, [(GameRunner) -> Void], Int, Double, Int) = lock.withLock {
                let c = commands
                commands = []
                let v = vsyncs
                vsyncs = 0
                return (stopping, pausedFlag, fastFlag, c, v, refreshRate, runAheadFlag)
            }
            for command in pending { command(self) }
            if stop { break }
            if isPaused { continue }
            // Wake-ups that weren't a screen refresh (a command, the timeout) run no frames.
            guard ticks > 0 else { continue }
            let keys = ControllerHub.shared.hotkeys(console: console)
            if keys.pause {
                if !pauseHeld {
                    pauseHeld = true
                    Task { @MainActor in self.setPaused(true) }
                    continue
                }
            } else {
                pauseHeld = false
            }
            for port in 0..<console.maxPlayers { session.pads[port] = ControllerHub.shared.state(port: port, console: console) }

            if keys.rewind, let rewind, let earlier = rewind.pop() {
                try? session.loadState(earlier)
                session.run(video: true, audio: false)
                renderer.present()
                continue
            }
            let speedUp = fast || keys.fastForward
            // A late wake-up owes at most three frames, so a stall doesn't turn into a burst.
            let locked = abs(av.fps - rate) / rate < 0.02
            let perTick = locked ? 1.0 : av.fps / max(rate, 1)
            let owed = perTick * Double(min(ticks, 3))
            pace += speedUp ? owed * 4 : owed
            var frames = Int(pace)
            pace -= Double(frames)
            frames = min(frames, 8)
            for i in 0..<frames {
                let last = i == frames - 1
                let t0 = CACurrentMediaTime()
                var state: Data?
                if ahead > 0, !speedUp, last {
                    // Run-ahead: run the real frame without drawing it, keep its state, run ahead with the same input and
                    // show that picture, then go back. The game answers a press that many frames sooner.
                    session.run(video: false, audio: true)
                    state = try? session.saveState()
                    if let saved = state {
                        for k in 1...ahead { session.run(video: k == ahead, audio: false) }
                        try? session.loadState(saved)
                    } else {
                        session.run(video: true, audio: false)
                    }
                } else {
                    session.run(video: last, audio: !speedUp, fastForward: speedUp)
                }
                let t1 = CACurrentMediaTime()
                if !speedUp { meter.tick(at: t1, shown: !session.lastFrameRepeated, coreSeconds: t1 - t0) }
                frameCounter += 1
                if let rewind, frameCounter % 2 == 0, let snapshot = state ?? (try? session.saveState()) { rewind.push(snapshot) }
            }
            if frames > 0 { renderer.present() }
            if frameCounter % 120 == 0 { housekeeping() }
        }

        // Quitting: the saves go up before anything is deleted.
        playedSeconds += Date().timeIntervalSince(lastStart)
        syncSaves()
        let result = meter.summary(game: game.title, console: game.console, core: session.name, renderer: rendererChoice.name,
                                   notes: ["audio underruns: \(rh_audio_underruns(session.audio))", "version: \(session.version)"])
        let done = DispatchSemaphore(value: 0)
        let model = self.model
        let longEnough = meter.seconds >= 20
        Task {
            if longEnough { await model?.addBenchmark(result) }
            let status = await vault.flush()
            if status.pending > 0 { log("Quit with \(status.pending) save(s) still waiting for the share.") }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 20)
        cleanUp()
    }

    private func housekeeping() {
        meter.note(memory: memoryFootprint())
        meter.note(thermal: thermalName(ProcessInfo.processInfo.thermalState), at: CACurrentMediaTime())
        syncSaves()
        guard let session else { return }
        let r = meter.summary(game: game.title, console: game.console, core: session.name, renderer: rendererChoice.name)
        let text = String(format: "%.0f%% speed  %.0f fps  1%% low %.0f  room %.0f%%  %.0f MB  %@",
                          r.speedPercent, r.shownFPS, r.slowest1PercentFPS, r.headroomPercent, r.peakMemoryMB, r.hottest)
        DispatchQueue.main.async { self.readout = text }
    }

    /// Copies whatever changed since last time into the vault: the battery save and any files the core wrote.
    private func syncSaves() {
        guard let session else { return }
        if let ram = session.saveRAM() {
            let sum = CRC32.checksum(ram)
            if sum != lastBattery {
                lastBattery = sum
                let vault = self.vault, key = batteryKey
                Task { await vault.record(key, data: ram) }
            }
        }
        snapshotFiles(record: true)
    }

    private func snapshotFiles(record: Bool) {
        let fm = FileManager.default
        let dir = prepared.saveDirectory
        for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
            let url = dir.appendingPathComponent(name)
            guard let attrs = try? fm.attributesOfItem(atPath: url.path), (attrs[.type] as? FileAttributeType) == .typeRegular,
                  let size = (attrs[.size] as? NSNumber)?.int64Value, let date = attrs[.modificationDate] as? Date, size > 0, size < 64 << 20 else { continue }
            if let old = fileStamps[name], old.0 == size, old.1 == date { continue }
            fileStamps[name] = (size, date)
            guard record, let data = try? Data(contentsOf: url) else { continue }
            let vault = self.vault
            let key = SaveKey(folder: saveFolder + "/files", name: name)
            Task { await vault.record(key, data: data) }
        }
    }

    private func cleanUp() {
        audio?.stop()
        audio = nil
        if let session, session.usesHardware { gl?.makeCurrent(); session.hardwareContextLost() }
        session?.close()
        session = nil
        gl = nil
        renderer = nil
        rewind = nil
        sessions.end(sessionRecord, policy: keep, keeping: prepared.keepable)
        let seconds = playedSeconds
        Task { @MainActor in
            self.link?.invalidate()
            self.link = nil
            self.finished = true
            if self.failure == nil { self.model?.finishedPlaying(self, seconds: seconds) }
        }
    }

    /// Called from the failure screen.
    @MainActor
    func dismissFailure() { model?.finishedPlaying(self, seconds: 0) }

    /// Where a core's framework sits inside the app.
    static func libraryPath(for framework: String) -> String? {
        guard let frameworks = Bundle.main.privateFrameworksPath else { return nil }
        let path = "\(frameworks)/\(framework).framework/\(framework)"
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }
}
