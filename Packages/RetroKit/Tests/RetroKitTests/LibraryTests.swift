import XCTest
@testable import RetroKit

final class LibraryTests: XCTestCase {
    func testNames() {
        XCTAssertEqual(GameNaming.parse("Moss Temple, The (USA) (Rev 1) [!]").title, "The Moss Temple")
        XCTAssertEqual(GameNaming.parse("Moss Temple, The (USA) (Rev 1) [!]").tags, ["USA", "Rev 1"])
        XCTAssertEqual(GameNaming.parse("Legend of Dusk, The - Embers (Europe)").title, "The Legend of Dusk - Embers")
        XCTAssertEqual(GameNaming.parse("comet_kart_64").title, "comet kart 64")
        XCTAssertEqual(GameNaming.slug("Pokémon – Édition #1!"), "pok-mon-dition-1")
        XCTAssertEqual(GameNaming.disc("Harbor Heist (USA) (Disc 2)")?.number, 2)
        XCTAssertEqual(GameNaming.disc("Harbor Heist (USA) (Disc 2)")?.base, "Harbor Heist (USA)")
        XCTAssertNil(GameNaming.disc("Disco Derby (USA)"))
    }

    func testFolderHints() {
        XCTAssertEqual(GameScanner.console(forFolder: "roms/Nintendo - Game Boy Advance/a.zip"), .gba)
        XCTAssertEqual(GameScanner.console(forFolder: "Games/PSX/a.chd"), .ps1)
        XCTAssertEqual(GameScanner.console(forFolder: "Games/GameCube/USA/a.iso"), .gamecube)
        XCTAssertEqual(GameScanner.console(forFolder: "Games/Game Boy/a.zip"), .gb)
        XCTAssertEqual(GameScanner.console(forFolder: "Games/Game Boy Color/a.zip"), .gbc)
        XCTAssertNil(GameScanner.console(forFolder: "Downloads/a.zip"))
    }

    func gameCubeHeader(_ id: String) -> Data {
        var d = Data(count: 0x440)
        d.replaceSubrange(0..<6, with: Data(id.utf8))
        d.replaceSubrange(0x1C..<0x20, with: Data([0xC2, 0x33, 0x9F, 0x3D]))
        return d
    }

    func playStationImage() -> Data {
        var d = Data(count: 0x9400)
        d.replaceSubrange(0x9320..<0x932B, with: Data("PLAYSTATION".utf8))
        return d
    }

    func testScanAMixedShare() async throws {
        let dir = tempDir("scan")
        let share = LocalShareClient(root: dir)
        let files: [(String, Data)] = [
            ("NES/Brickyard Bros. (USA).nes", bytes("nes")),
            ("SNES/Moss Temple, The (USA).sfc", bytes("snes")),
            ("SNES/Zipped Game (Europe).zip", bytes("zip")),
            ("GB/Pocket Orchard (World).gb", bytes("gb")),
            ("handhelds/Neon Harbor (USA).gbc", bytes("gbc")),
            ("handhelds/Starlane Courier (USA).gba", bytes("gba")),
            ("N64/Comet Kart (USA).z64", bytes("n64")),
            ("N64/Comet Kart (Japan).v64", bytes("n64")),
            ("PSX/Rail Baron (USA).cue", bytes("FILE \"Rail Baron (USA) (Track 1).bin\" BINARY\n  TRACK 01 MODE2/2352\nFILE \"Rail Baron (USA) (Track 2).bin\" BINARY\n  TRACK 02 AUDIO\n")),
            ("PSX/Rail Baron (USA) (Track 1).bin", Data(count: 5000)),
            ("PSX/Rail Baron (USA) (Track 2).bin", Data(count: 3000)),
            ("PSX/Harbor Heist (USA) (Disc 1).chd", Data(count: 100)),
            ("PSX/Harbor Heist (USA) (Disc 2).chd", Data(count: 200)),
            ("PSX/Dusk Protocol (USA).m3u", bytes("Dusk Protocol (USA) (Disc 1).chd\nDusk Protocol (USA) (Disc 2).chd\n")),
            ("PSX/Dusk Protocol (USA) (Disc 1).chd", Data(count: 10)),
            ("PSX/Dusk Protocol (USA) (Disc 2).chd", Data(count: 20)),
            ("discs/Tidal Racer DX (USA).iso", gameCubeHeader("GTRE01")),
            ("discs/Skyline Derby 2 (USA).bin", playStationImage()),
            ("discs/mystery.iso", Data(count: 0x9400)),
            ("GameCube/Paper Pirates (USA).rvz", Data(count: 64)),
            ("Downloads/loose.zip", bytes("zip")),
            ("GameCube/too big.7z", bytes("7z")),
            ("notes.txt", bytes("not a game")),
            ("Snow Day/saves/snes/x/battery.srm", bytes("save")),
        ]
        for (path, data) in files {
            try await share.makeDirectory(SharePath.parent(path))
            try await share.write(path, data: data)
        }
        let result = try await GameScanner().scan(share)
        let byTitle = Dictionary(result.games.map { ("\($0.console.rawValue):\($0.title)", $0) }, uniquingKeysWith: { a, _ in a })
        XCTAssertNotNil(byTitle["nes:Brickyard Bros."])
        XCTAssertNotNil(byTitle["snes:The Moss Temple"])
        XCTAssertNotNil(byTitle["snes:Zipped Game"])
        XCTAssertNotNil(byTitle["gb:Pocket Orchard"])
        XCTAssertNotNil(byTitle["gbc:Neon Harbor"])
        XCTAssertNotNil(byTitle["gba:Starlane Courier"])
        XCTAssertEqual(result.games.filter { $0.console == .n64 }.count, 2)
        let rail = try XCTUnwrap(byTitle["ps1:Rail Baron"])
        XCTAssertEqual(rail.parts.count, 2)
        XCTAssertEqual(rail.size, Int64(files[8].1.count) + 8000)
        let heist = try XCTUnwrap(byTitle["ps1:Harbor Heist"])
        XCTAssertEqual(heist.discCount, 2)
        XCTAssertEqual(heist.size, 300)
        let dusk = try XCTUnwrap(byTitle["ps1:Dusk Protocol"])
        XCTAssertEqual(dusk.discCount, 2)
        XCTAssertEqual(result.games.filter { $0.title.hasPrefix("Dusk Protocol") }.count, 1, "the playlist's discs aren't listed again")
        XCTAssertEqual(byTitle["gamecube:Tidal Racer DX"]?.console, .gamecube)
        XCTAssertEqual(byTitle["ps1:Skyline Derby 2"]?.console, .ps1)
        XCTAssertNotNil(byTitle["gamecube:Paper Pirates"])
        XCTAssertEqual(result.games.count, 14)
        let skipped = Dictionary(result.skipped.map { ($0.path, $0.reason) }, uniquingKeysWith: { a, _ in a })
        XCTAssertNotNil(skipped["discs/mystery.iso"])
        XCTAssertNotNil(skipped["Downloads/loose.zip"])
        XCTAssertTrue(skipped["GameCube/too big.7z"]?.contains(".rvz") ?? false)
        XCTAssertFalse(result.games.contains { $0.path.hasPrefix("Snow Day/") })
        let id = try await DiscSniffer.gameCubeID(of: "discs/Tidal Racer DX (USA).iso", on: share)
        XCTAssertEqual(id, "GTRE01")
        XCTAssertTrue(rail.saveFolder.hasPrefix("saves/ps1/rail-baron-"))
    }

    func testCartridgeChecksums() {
        let rom = randomData(4096, seed: 4)
        let withHeader = Data([0x4E, 0x45, 0x53, 0x1A] + [UInt8](repeating: 0, count: 12)) + rom
        XCTAssertEqual(CartridgeInfo.checksum(withHeader, console: .nes), CRC32.hex(CRC32.checksum(rom)))
        let copier = Data(count: 512) + rom
        XCTAssertEqual(CartridgeInfo.checksum(copier, console: .snes), CRC32.hex(CRC32.checksum(rom)))
        var z64 = Data([0x80, 0x37, 0x12, 0x40]) + randomData(0x40, seed: 2)
        z64.replaceSubrange(0x3B..<0x3F, with: Data("NKTE".utf8))
        var v64 = [UInt8](z64)
        for i in stride(from: 0, to: v64.count, by: 2) { v64.swapAt(i, i + 1) }
        var n64 = [UInt8](z64)
        for i in stride(from: 0, to: n64.count, by: 4) { n64.swapAt(i, i + 3); n64.swapAt(i + 1, i + 2) }
        XCTAssertEqual(CartridgeInfo.n64BigEndian(Data(v64)), z64)
        XCTAssertEqual(CartridgeInfo.n64BigEndian(Data(n64)), z64)
        XCTAssertEqual(CartridgeInfo.checksum(Data(v64), console: .n64), CartridgeInfo.checksum(z64, console: .n64))
        XCTAssertEqual(CartridgeInfo.n64ID(Data(n64)), "NKTE")
    }

    func testLibraryRecentsFavoritesSearch() throws {
        var library = Library()
        let titles = ["Moss Temple", "Comet Kart", "Marble Monk", "Pokémon Orchard", "Super Brickyard Bros.", "Lantern Quest"]
        library.apply(scan: titles.enumerated().map { GameFile(console: .snes, path: "snes/\($0.element).sfc", size: Int64($0.offset), modified: nil) })
        let ids = Dictionary(library.games.map { ($0.title, $0.id) }, uniquingKeysWith: { a, _ in a })
        library.markPlayed(ids["Comet Kart"]!, at: Date(timeIntervalSince1970: 100), seconds: 60)
        library.markPlayed(ids["Moss Temple"]!, at: Date(timeIntervalSince1970: 200), seconds: 30)
        library.toggleFavorite(ids["Marble Monk"]!)
        XCTAssertEqual(library.lastPlayed?.title, "Moss Temple")
        XCTAssertEqual(library.recents().map { $0.title }, ["Moss Temple", "Comet Kart"])
        XCTAssertEqual(library.favorites().map { $0.title }, ["Marble Monk"])
        XCTAssertEqual(library.search("moss").first?.title, "Moss Temple")
        XCTAssertEqual(library.search("pokemon").first?.title, "Pokémon Orchard")
        XCTAssertEqual(library.search("brick").first?.title, "Super Brickyard Bros.")
        XCTAssertEqual(library.search("cmoet").first?.title, "Comet Kart", "a swapped pair of letters still finds it")
        XCTAssertEqual(library.search("lantren quest").first?.title, "Lantern Quest")
        XCTAssertTrue(library.search("zzzz").isEmpty)
        // A rescan keeps favourites and play time, and what was learned about unchanged files.
        library.games[0].checksum = "ABCD1234"
        let first = library.games[0]
        library.apply(scan: library.games.map { GameFile(console: $0.console, path: $0.path, size: $0.size, modified: nil) })
        XCTAssertEqual(library.game(first.id)?.checksum, "ABCD1234")
        XCTAssertEqual(library.favorites().count, 1)
        let round = try Library.decode(try library.encoded())
        XCTAssertEqual(round.games.count, 6)
        XCTAssertEqual(round.record(ids["Comet Kart"]!).secondsPlayed, 60)
    }

    func testSessionsAreDeletedOnQuitAndAtLaunch() throws {
        let caches = tempDir("caches")
        let clock = Box(Date(timeIntervalSince1970: 1_000_000))
        let store = SessionStore(caches: caches, now: { clock.value })
        store.cleanUpAtLaunch(policy: .deleteOnQuit)
        var session = try store.begin(gameID: "abc")
        let disc = session.folder.appendingPathComponent("game.iso")
        try randomData(1000).write(to: disc)
        XCTAssertTrue(FileManager.default.fileExists(atPath: disc.path))

        // Home, then back within half an hour: still there.
        store.suspend(&session)
        clock.mutate { $0 += 29 * 60 }
        XCTAssertTrue(store.resume(&session))
        XCTAssertTrue(FileManager.default.fileExists(atPath: disc.path))
        // Home, then back after half an hour: gone.
        store.suspend(&session)
        clock.mutate { $0 += 31 * 60 }
        XCTAssertFalse(store.resume(&session))
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.folder.path))

        // Killed without warning: the next launch clears what was left.
        let orphan = try store.begin(gameID: "def")
        try randomData(10).write(to: orphan.folder.appendingPathComponent("game.iso"))
        let relaunched = SessionStore(caches: caches, now: { clock.value })
        XCTAssertEqual(relaunched.cleanUpAtLaunch(policy: .deleteOnQuit), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.folder.path))

        // Quit deletes.
        let third = try relaunched.begin(gameID: "ghi")
        try randomData(10).write(to: third.folder.appendingPathComponent("game.iso"))
        relaunched.end(third, policy: .deleteOnQuit)
        XCTAssertFalse(FileManager.default.fileExists(atPath: third.folder.path))
    }

    func testKeepRecentGamesUpToALimit() throws {
        let caches = tempDir("kept")
        let clock = Box(Date(timeIntervalSince1970: 2_000_000))
        let store = SessionStore(caches: caches, now: { clock.value })
        let policy = KeepPolicy.keepRecent(maxBytes: 2500)
        store.cleanUpAtLaunch(policy: policy)
        for (i, id) in ["one", "two", "three"].enumerated() {
            clock.mutate { $0 += 100 }
            let session = try store.begin(gameID: id)
            let file = session.folder.appendingPathComponent("game.iso")
            try randomData(1000, seed: UInt64(i)).write(to: file)
            store.end(session, policy: policy, keeping: [file])
        }
        XCTAssertNil(store.kept(gameID: "one", name: "game.iso", size: 1000), "the oldest was dropped to fit")
        XCTAssertNotNil(store.kept(gameID: "two", name: "game.iso", size: 1000))
        XCTAssertNotNil(store.kept(gameID: "three", name: "game.iso", size: 1000))
        XCTAssertNil(store.kept(gameID: "three", name: "game.iso", size: 999), "a copy of the wrong size isn't trusted")
        XCTAssertLessThanOrEqual(store.keptBytes(), 2500)
        XCTAssertThrowsError(try store.ensureRoom(for: 10 << 30, free: 1 << 30))
        XCTAssertNoThrow(try store.ensureRoom(for: 100, free: 10 << 30))
        // Switching back to "delete when I quit" clears kept games at the next launch.
        store.cleanUpAtLaunch(policy: .deleteOnQuit)
        XCTAssertEqual(store.keptBytes(), 0)
    }

    func testSpeedAndFrameRateAreCountedSeparately() {
        // Ten seconds at full speed, but the game only draws every other frame.
        var meter = SpeedMeter(nativeFPS: 60)
        for i in 0..<600 {
            meter.tick(at: Double(i) / 60, shown: i % 2 == 0, coreSeconds: 0.008)
        }
        meter.note(memory: 300 << 20)
        meter.note(thermal: "nominal", at: 0)
        meter.note(thermal: "fair", at: 6)
        meter.note(thermal: "fair", at: 10)
        let r = meter.summary(game: "Tidal Racer DX", console: .gamecube, core: "dolphin", renderer: "metal")
        XCTAssertEqual(r.speedPercent, 100, accuracy: 0.5)
        XCTAssertEqual(r.shownFPS, 30, accuracy: 0.5)
        XCTAssertEqual(r.slowest1PercentFPS, 60, accuracy: 1)
        XCTAssertEqual(r.headroomPercent, 208, accuracy: 2)
        XCTAssertEqual(r.peakMemoryMB, 300, accuracy: 0.1)
        XCTAssertEqual(r.hottest, "fair")
        XCTAssertTrue(r.holdsFullSpeed)

        // Slow: 45 emulated frames a second with a stutter.
        var slow = SpeedMeter(nativeFPS: 60)
        var t = 0.0
        for i in 0..<450 { t += i % 50 == 0 ? 0.1 : 1.0 / 45; slow.tick(at: t, shown: true, coreSeconds: 0.021) }
        let s = slow.summary(game: "Slow", console: .gamecube, core: "dolphin", renderer: "metal")
        XCTAssertLessThan(s.speedPercent, 76)
        XCTAssertLessThan(s.slowest1PercentFPS, 12)
        XCTAssertFalse(s.holdsFullSpeed)
        let report = BenchmarkReport(app: "Snow Day 0.1.0", device: "AppleTV14,1", system: "tvOS 27.2", results: [r, s])
        let text = report.text()
        XCTAssertTrue(text.contains("Tidal Racer DX"))
        XCTAssertTrue(text.contains("below full speed"))
        XCTAssertTrue(text.contains("GameCube: 0 of 2"), "ten seconds isn't long enough to count as a pass")
    }

    func testBIOSCheckSaysWhatIsMissingAndWhere() async throws {
        let dir = tempDir("bios")
        let share = LocalShareClient(root: dir)
        var (check, message) = await CoreCatalog.checkBIOS(for: .ps1, on: share, appFolder: "Snow Day")
        XCTAssertEqual(check.missing, ["scph5501.bin"])
        XCTAssertTrue(message?.contains("Snow Day/bios") ?? false)
        try await share.makeDirectory("Snow Day/bios")
        try await share.write("Snow Day/bios/SCPH5501.BIN", data: bytes("not really a bios"))
        (check, message) = await CoreCatalog.checkBIOS(for: .ps1, on: share, appFolder: "Snow Day")
        XCTAssertEqual(check.wrong, ["scph5501.bin"])
        XCTAssertTrue(message?.contains("isn't the file the emulator expects") ?? false)
        let (none, nothing) = await CoreCatalog.checkBIOS(for: .n64, on: share, appFolder: "Snow Day")
        XCTAssertTrue(none.ok)
        XCTAssertNil(nothing)
        // Every core is kept away from JIT, and Snes9x, DuckStation and Angrylion never appear.
        XCTAssertEqual(CoreCatalog.mupen.baseOptions["mupen64plus-cpucore"], "cached_interpreter")
        XCTAssertEqual(CoreCatalog.swanstation.baseOptions["swanstation_CPU_ExecutionMode"], "CachedInterpreter")
        XCTAssertEqual(CoreCatalog.beetlePSX.baseOptions["beetle_psx_hw_cpu_dynarec"], "disabled")
        XCTAssertFalse(CoreCatalog.all.contains { $0.id.contains("snes9x") || $0.id == "duckstation" })
        XCTAssertFalse(CoreCatalog.mupen.renderers.contains { $0.id.contains("angrylion") })
        for console in Console.allCases { XCTAssertFalse(CoreCatalog.cores(for: console).isEmpty) }
    }
}

final class ZipTests: XCTestCase {
    /// A zip with stored (uncompressed) entries, built by hand.
    func storedZip(_ files: [(String, Data)]) -> Data {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
        func le32(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)] }
        var body = [UInt8](), dir = [UInt8]()
        for (name, data) in files {
            let n = [UInt8](name.utf8), crc = Int(CRC32.checksum(data)), offset = body.count
            var local: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
            for part in [le16(20), le16(0), le16(0), le16(0), le16(0), le32(crc), le32(data.count), le32(data.count), le16(n.count), le16(0)] { local += part }
            body += local
            body += n
            body += [UInt8](data)
            var central: [UInt8] = [0x50, 0x4B, 0x01, 0x02]
            for part in [le16(20), le16(20), le16(0), le16(0), le16(0), le16(0), le32(crc), le32(data.count), le32(data.count),
                         le16(n.count), le16(0), le16(0), le16(0), le16(0), le32(0), le32(offset)] { central += part }
            dir += central
            dir += n
        }
        var end: [UInt8] = [0x50, 0x4B, 0x05, 0x06]
        for part in [le16(0), le16(0), le16(files.count), le16(files.count), le32(dir.count), le32(body.count), le16(0)] { end += part }
        return Data(body + dir + end)
    }

    func testReadsGamesOutOfAZip() throws {
        let rom = randomData(20_000, seed: 8)
        let zip = try ZipReader(storedZip([("readme.txt", bytes("hello")), ("folder/", Data()), ("Moss Temple (USA).sfc", rom)]))
        XCTAssertEqual(zip.entries.map { $0.name }, ["readme.txt", "Moss Temple (USA).sfc"])
        let entry = try XCTUnwrap(zip.firstEntry(withExtensions: ["sfc", "smc"]))
        XCTAssertEqual(try zip.extract(entry), rom)
        XCTAssertNil(zip.firstEntry(withExtensions: ["nes"]))
        XCTAssertThrowsError(try ZipReader(bytes("this is not a zip file at all, just some text")))
        var damaged = storedZip([("a.nes", rom)])
        damaged[100] ^= 0xFF
        let bad = try ZipReader(damaged)
        XCTAssertThrowsError(try bad.extract(bad.entries[0]), "a damaged game is refused, not played")
    }
}

final class ScanResilienceTests: XCTestCase {
    func testAnUnreadableFolderIsSkippedAndTheAppFolderIsLeftOut() async throws {
        let root = tempDir("scan-resilience")
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("NES"), withIntermediateDirectories: true)
        try tinyNESROM().write(to: root.appendingPathComponent("NES/Snowball Fight.nes"))
        try fm.createDirectory(at: root.appendingPathComponent("Snow Day/bios"), withIntermediateDirectories: true)
        try Data(count: 512).write(to: root.appendingPathComponent("Snow Day/bios/scph5501.bin"))
        try fm.createDirectory(at: root.appendingPathComponent("Locked"), withIntermediateDirectories: true)
        let share = FaultyShareClient(LocalShareClient(root: root))
        share.set(.refuseFolder("Locked"))
        let result = try await GameScanner().scan(share, skipping: ["Snow Day"])
        XCTAssertEqual(result.games.map(\.title), ["Snowball Fight"])
        XCTAssertTrue(result.skipped.contains { $0.path == "Locked" }, "the refusal is reported, not fatal")
        XCTAssertFalse(result.games.contains { $0.path.hasPrefix("Snow Day") }, "BIOS files in the app's folder aren't games")
    }
}
