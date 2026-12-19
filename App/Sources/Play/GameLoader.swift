// Snow Day: gets a game from the share to where its emulator can read it.
// Cartridge games go straight into memory. Disc games are copied into a session folder that is deleted on quit.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import RetroKit

struct PreparedGame {
    enum Media {
        case memory(Data, name: String)
        case file(URL)
    }
    var media: Media
    var session: SessionStore.Session
    var saveDirectory: URL
    var systemDirectory: URL
    /// Disc images in the session folder, kept after quitting when "Keep recent games" is on.
    var keepable: [URL]
}

struct GameLoader {
    struct Problem: Error { var message: String }

    let model: AppModel
    let share: ShareClient

    func prepare(_ game: GameFile, core: CoreDescriptor, progress: @escaping @Sendable (String, Double) -> Void) async throws -> PreparedGame {
        let sessions = model.sessions
        let vault = model.vault
        let policy = await model.settings.keep
        let session = try sessions.begin(gameID: game.id)
        do {
            let saveDir = session.folder.appendingPathComponent("saves")
            let systemDir = session.folder.appendingPathComponent("system")
            let fm = FileManager.default
            try fm.createDirectory(at: saveDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: systemDir, withIntermediateDirectories: true)

            // BIOS files, for the consoles that need one.
            if !CoreCatalog.bios(for: game.console).isEmpty, let savesShare = await model.saves {
                progress("Checking the BIOS", 0)
                let (check, message) = await CoreCatalog.checkBIOS(for: game.console, on: savesShare, appFolder: AppInfo.shareFolder)
                if !check.ok, core.id != "pcsx-rearmed", let message { throw Problem(message: message) }
                let folder = SharePath.join(AppInfo.shareFolder, CoreCatalog.biosFolder)
                for entry in (try? await savesShare.listIfPresent(folder)) ?? [] where !entry.isDirectory && entry.size < 16 << 20 {
                    if let data = try? await savesShare.readAll(entry.path) {
                        try? data.write(to: systemDir.appendingPathComponent(entry.name.lowercased()))
                    }
                }
            }

            // Memory cards and other save files the core keeps as files.
            let filesFolder = game.saveFolder + "/files"
            for name in await vault.names(in: filesFolder) {
                do {
                    if let restored = try await vault.restore(SaveKey(folder: filesFolder, name: name)) {
                        try restored.data.write(to: saveDir.appendingPathComponent(name))
                    }
                } catch SaveVault.VaultError.unknownWhileOffline {
                    throw Problem(message: "The server is away, so your save for \(game.title) can't be loaded. Try again when it's back, so nothing gets overwritten.")
                }
            }

            if game.console.loadsIntoMemory {
                progress("Loading from the share", 0)
                var data = try await Downloader.data(from: share, path: game.path) { p in progress("Loading from the share", p.fraction) }
                var name = SharePath.name(game.path)
                if SharePath.ext(game.path) == "zip" {
                    let zip = try ZipReader(data)
                    let wanted = Console.allCases.first { $0 == game.console }!.romExtensions
                    guard let entry = zip.firstEntry(withExtensions: wanted) else {
                        throw Problem(message: "There's no \(game.console.name) game inside \(name).")
                    }
                    data = try zip.extract(entry)
                    name = SharePath.name(entry.name)
                } else if SharePath.ext(game.path) == "7z" {
                    progress("Unpacking", 1)
                    let archive: SevenZipReader
                    do { archive = try SevenZipReader(data) } catch {
                        throw Problem(message: "\(name) couldn't be opened as a 7z archive. If it uses PPMd compression, repack it with LZMA2 or zip it.")
                    }
                    let wanted = game.console.romExtensions
                    guard let entry = archive.firstEntry(withExtensions: wanted) else {
                        throw Problem(message: "There's no \(game.console.name) game inside \(name).")
                    }
                    do { data = try archive.extract(entry) } catch {
                        throw Problem(message: "\(name) couldn't be unpacked. The archive may be damaged, or use a compression Snow Day can't read (PPMd).")
                    }
                    name = SharePath.name(entry.name)
                }
                if core.id == "bsnes" {
                    // bsnes only reads a game from a file, so Super NES games get a small copy in the session folder.
                    let file = session.folder.appendingPathComponent(name)
                    try data.write(to: file)
                    return PreparedGame(media: .file(file), session: session, saveDirectory: saveDir, systemDirectory: systemDir, keepable: [])
                }
                return PreparedGame(media: .memory(data, name: name), session: session, saveDirectory: saveDir, systemDirectory: systemDir, keepable: [])
            }

            // Disc games: every file the game needs, side by side in one folder.
            var paths = [game.path]
            for part in game.parts where !paths.contains(part) { paths.append(part) }
            let discFolder = session.folder.appendingPathComponent("disc")
            try fm.createDirectory(at: discFolder, withIntermediateDirectories: true)
            var sizes: [String: Int64] = [:]
            for path in paths { sizes[path] = try await share.stat(path).size }
            let total = max(1, sizes.values.reduce(0, +))
            var keepable: [URL] = []
            var launchFile = discFolder.appendingPathComponent(SharePath.name(game.path))
            var missing: [String] = []
            for path in paths {
                let name = SharePath.name(path)
                if let kept = sessions.kept(gameID: game.id, name: name, size: sizes[path] ?? -1) {
                    // Already on the Apple TV from last time: use it where it is.
                    try? fm.linkItem(at: kept, to: discFolder.appendingPathComponent(name))
                    if !fm.fileExists(atPath: discFolder.appendingPathComponent(name).path) {
                        try fm.copyItem(at: kept, to: discFolder.appendingPathComponent(name))
                    }
                } else {
                    missing.append(path)
                }
            }
            let needed = missing.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
            do {
                try sessions.ensureRoom(for: needed)
            } catch SessionStore.SpaceError.notEnough(let need, let free) {
                let gb = { (b: Int64) in String(format: "%.1f GB", Double(b) / 1_073_741_824) }
                throw Problem(message: "\(game.title) needs \(gb(need)) free on the Apple TV and there is \(gb(free)). Delete an app or some kept games and try again.")
            }
            var done: Int64 = 0
            for path in missing {
                try Task.checkCancellation()
                let name = SharePath.name(path)
                let base = done
                try await Downloader.file(from: share, path: path, to: discFolder.appendingPathComponent(name)) { p in
                    let fraction = Double(base + p.bytesDone) / Double(total)
                    let rate = p.bytesPerSecond > 0 ? String(format: " at %.0f MB/s", p.bytesPerSecond / 1_048_576) : ""
                    progress("Copying \(name)\(rate)", fraction)
                }
                done += sizes[path] ?? 0
            }
            for path in paths { keepable.append(discFolder.appendingPathComponent(SharePath.name(path))) }
            launchFile = discFolder.appendingPathComponent(SharePath.name(game.path))
            _ = policy
            return PreparedGame(media: .file(launchFile), session: session, saveDirectory: saveDir, systemDirectory: systemDir, keepable: keepable)
        } catch {
            sessions.end(session, policy: .deleteOnQuit)
            throw error
        }
    }
}

extension Console {
    /// Extensions a cartridge of this console can have inside an archive.
    var romExtensions: [String] {
        switch self {
        case .nes: return ["nes", "unf", "unif"]
        case .snes: return ["sfc", "smc", "swc", "fig"]
        case .gb: return ["gb", "sgb", "gbc"]
        case .gbc: return ["gbc", "gb"]
        case .gba: return ["gba", "agb"]
        case .n64: return ["z64", "n64", "v64"]
        case .ps1: return ["cue", "chd", "m3u", "pbp", "bin", "iso", "img"]
        case .gamecube: return ["iso", "gcm", "rvz", "ciso", "gcz"]
        }
    }
}
