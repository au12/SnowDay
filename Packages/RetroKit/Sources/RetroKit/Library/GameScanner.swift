import Foundation

/// One playable thing found on the share.
public struct GameFile: Codable, Hashable, Sendable, Identifiable {
    /// Stable id made from the path, so favourites and saves survive a rescan.
    public var id: String
    public var console: Console
    /// The file to launch: a ROM, a .cue, a .m3u, a .chd, a disc image or an archive.
    public var path: String
    public var title: String
    /// "USA", "Europe", "Rev 1" and so on, lifted from the file name.
    public var tags: [String]
    public var size: Int64
    public var modified: Date?
    /// Other files that belong to this game (the .bin tracks of a .cue, the discs of a .m3u).
    public var parts: [String]
    public var discCount: Int
    /// CRC32 of a cartridge, or the serial of a disc, once known.
    public var checksum: String?
    public var serial: String?

    public init(console: Console, path: String, size: Int64, modified: Date?) {
        self.id = stableID(path.lowercased())
        self.console = console
        self.path = path
        let parsed = GameNaming.parse(SharePath.stem(path))
        self.title = parsed.title
        self.tags = parsed.tags
        self.size = size
        self.modified = modified
        self.parts = []
        self.discCount = 1
    }

    /// Folder name for this game's saves: readable, and unique through the id.
    public var saveFolder: String {
        "saves/\(console.rawValue)/\(GameNaming.slug(title))-\(id.prefix(8))"
    }

    public var totalSize: Int64 { size }
    public var isArchive: Bool { ["zip", "7z"].contains(SharePath.ext(path)) }
}

public enum GameNaming {
    /// "Moss Temple, The (USA) (Rev 1) [!]" becomes title "The Moss Temple" with tags ["USA", "Rev 1"].
    public static func parse(_ stem: String) -> (title: String, tags: [String]) {
        var title = ""
        var tags: [String] = []
        var depth = 0
        var current = ""
        for ch in stem {
            if ch == "(" || ch == "[" {
                if depth == 0 { current = "" }
                depth += 1
            } else if ch == ")" || ch == "]" {
                depth = max(0, depth - 1)
                if depth == 0, ch == ")" {
                    let tag = current.trimmingCharacters(in: .whitespaces)
                    if !tag.isEmpty { tags.append(tag) }
                }
            } else if depth > 0 {
                current.append(ch)
            } else {
                title.append(ch)
            }
        }
        title = title.replacingOccurrences(of: "_", with: " ")
        while title.contains("  ") { title = title.replacingOccurrences(of: "  ", with: " ") }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " -,"))
        for article in ["The", "A", "An", "Le", "La", "Les", "Der", "Die", "Das"] {
            let suffix = ", \(article)"
            if title.hasSuffix(suffix) {
                title = "\(article) " + title.dropLast(suffix.count)
            } else if let range = title.range(of: "\(suffix) - ") {
                title = "\(article) " + title[..<range.lowerBound] + " - " + title[range.upperBound...]
            }
        }
        if title.isEmpty { title = stem }
        return (title, tags)
    }

    public static func slug(_ text: String) -> String {
        var out = ""
        for scalar in text.lowercased().unicodeScalars {
            if (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57) {
                out.unicodeScalars.append(scalar)
            } else if !out.hasSuffix("-") {
                out.append("-")
            }
        }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return out.isEmpty ? "game" : String(out.prefix(48))
    }

    /// "Game (Disc 2)" → ("Game", 2).
    public static func disc(_ stem: String) -> (base: String, number: Int)? {
        let lower = stem.lowercased()
        for marker in ["(disc ", "(disk ", "(cd "] {
            guard let start = lower.range(of: marker), let end = lower[start.upperBound...].firstIndex(of: ")") else { continue }
            let digits = lower[start.upperBound..<end].prefix { $0.isNumber }
            guard let n = Int(digits) else { continue }
            var base = stem
            base.removeSubrange(start.lowerBound...end)
            while base.contains("  ") { base = base.replacingOccurrences(of: "  ", with: " ") }
            return (base.trimmingCharacters(in: .whitespaces), n)
        }
        return nil
    }
}

/// Turns a folder tree into games. Works from names alone, so a scan is one listing per folder; the few
/// ambiguous files (.iso, .bin, .chd, archives) are settled by their folder or a small read.
public struct GameScanner: Sendable {
    public struct Result: Sendable {
        public var games: [GameFile] = []
        /// Files that looked like games but couldn't be placed, with the reason in plain words.
        public var skipped: [(path: String, reason: String)] = []
        public var filesSeen = 0
    }

    public init() {}

    static let ambiguous: Set<String> = ["iso", "bin", "img", "chd", "zip", "7z"]

    public static func console(forExtension ext: String) -> Console? {
        Console.allCases.first { $0.ownExtensions.contains(ext) }
    }

    /// The console a folder name points at, looking from the file's own folder upward.
    public static func console(forFolder path: String) -> Console? {
        for part in SharePath.parent(path).split(separator: "/").reversed() {
            let name = part.lowercased().replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            if let hit = Console.allCases.first(where: { $0.folderHints.contains(name) }) { return hit }
            // "Nintendo - Game Boy Advance" and similar: longest hint that ends the name wins.
            let match = Console.allCases.flatMap { c in c.folderHints.map { (c, $0) } }
                .filter { name.hasSuffix(" " + $0.1) }
                .max { $0.1.count < $1.1.count }
            if let match { return match.0 }
        }
        return nil
    }

    /// `skipping` is folders to leave out, such as the app's own folder of saves and BIOS files.
    public func scan(_ share: ShareClient, root: String = "", skipping: Set<String> = [], progress: (@Sendable (Int) -> Void)? = nil) async throws -> Result {
        var entries: [ShareEntry] = []
        var refused: [(String, String)] = []
        try await share.walk(root, skipping: skipping, unreadable: { folder, error in
            refused.append((folder, "This folder couldn't be read: \(error.plainDescription)"))
        }) { entry in
            entries.append(entry)
            if entries.count % 200 == 0 { progress?(entries.count) }
        }
        var result = try await build(entries, share: share)
        result.skipped.append(contentsOf: refused)
        return result
    }

    /// Classifies a flat list of files. `share` is only used for the small reads that settle ambiguous files.
    public func build(_ entries: [ShareEntry], share: ShareClient?) async throws -> Result {
        var result = Result()
        result.filesSeen = entries.count
        let byPath = Dictionary(entries.map { ($0.path.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        var claimed = Set<String>()          // files that belong to a .cue or .m3u
        var games: [GameFile] = []

        // Playlists and cue sheets first: they own other files.
        for entry in entries where SharePath.ext(entry.path) == "m3u" {
            guard let share, let text = try? await share.readAll(entry.path), text.count < 64 << 10 else { continue }
            let lines = String(decoding: text, as: UTF8.self).split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
            var game = GameFile(console: .ps1, path: entry.path, size: 0, modified: entry.modified)
            for line in lines {
                let part = SharePath.join(SharePath.parent(entry.path), line)
                guard let found = byPath[part.lowercased()] else { continue }
                game.parts.append(found.path)
                claimed.insert(found.path.lowercased())
            }
            guard !game.parts.isEmpty else { result.skipped.append((entry.path, "The playlist doesn't point at any file that's here.")); continue }
            game.discCount = game.parts.count
            games.append(game)
        }
        for entry in entries where SharePath.ext(entry.path) == "cue" {
            var game = GameFile(console: .ps1, path: entry.path, size: entry.size, modified: entry.modified)
            if let share, entry.size < 64 << 10, let text = try? await share.readAll(entry.path) {
                for name in CueSheet.files(String(decoding: text, as: UTF8.self)) {
                    let part = SharePath.join(SharePath.parent(entry.path), name)
                    if let found = byPath[part.lowercased()] {
                        game.parts.append(found.path)
                        game.size += found.size
                    }
                }
            } else {
                // Without reading it: tracks share the cue's name.
                let stem = SharePath.join(SharePath.parent(entry.path), SharePath.stem(entry.path)).lowercased()
                for other in entries where SharePath.ext(other.path) == "bin" && other.path.lowercased().hasPrefix(stem) {
                    game.parts.append(other.path)
                    game.size += other.size
                }
            }
            if game.parts.isEmpty { result.skipped.append((entry.path, "The .cue file's .bin is missing.")); continue }
            if claimed.contains(entry.path.lowercased()) {
                // Part of a playlist: its tracks are claimed too, and it isn't listed by itself.
                for p in game.parts { claimed.insert(p.lowercased()) }
                if let i = games.firstIndex(where: { $0.parts.contains(entry.path) }) {
                    games[i].size += game.size
                    games[i].parts.append(contentsOf: game.parts)
                }
                continue
            }
            for p in game.parts { claimed.insert(p.lowercased()) }
            games.append(game)
        }

        for entry in entries {
            let ext = SharePath.ext(entry.path)
            let lower = entry.path.lowercased()
            if claimed.contains(lower) || ext == "cue" || ext == "m3u" { continue }
            if let console = GameScanner.console(forExtension: ext) {
                games.append(GameFile(console: console, path: entry.path, size: entry.size, modified: entry.modified))
                continue
            }
            guard GameScanner.ambiguous.contains(ext) else { continue }
            var console = GameScanner.console(forFolder: entry.path)
            if ext == "zip" || ext == "7z" {
                // An archive can hold any cartridge. Only the folder can say which without downloading it.
                guard let console, console.loadsIntoMemory || ext == "zip" else {
                    if GameScanner.console(forFolder: entry.path) == nil {
                        result.skipped.append((entry.path, "Put archives in a folder named after their console, such as SNES or N64."))
                    } else {
                        result.skipped.append((entry.path, "7z discs are too large to unpack on an Apple TV. Use .chd or .rvz instead."))
                    }
                    continue
                }
                games.append(GameFile(console: console, path: entry.path, size: entry.size, modified: entry.modified))
                continue
            }
            if ext == "chd" { console = console ?? .ps1 }           // of these eight consoles only PlayStation uses CHD
            if console == nil || console?.usesDiscs == false, let share {
                console = try? await DiscSniffer.console(of: entry, on: share)
            }
            guard let console, console.usesDiscs else {
                if ext != "bin" { result.skipped.append((entry.path, "Couldn't tell which console this disc image is for.")) }
                continue
            }
            games.append(GameFile(console: console, path: entry.path, size: entry.size, modified: entry.modified))
        }

        // Loose discs of one game ("Game (Disc 1).chd", "Game (Disc 2).chd") become one entry.
        var merged: [GameFile] = []
        var discSets: [String: [(Int, GameFile)]] = [:]
        for game in games {
            if game.console.usesDiscs, game.discCount == 1, let (base, n) = GameNaming.disc(SharePath.stem(game.path)) {
                let key = "\(game.console.rawValue)|\(SharePath.parent(game.path))|\(base)".lowercased()
                discSets[key, default: []].append((n, game))
            } else {
                merged.append(game)
            }
        }
        for (_, set) in discSets {
            let ordered = set.sorted { $0.0 < $1.0 }
            var first = ordered[0].1
            if ordered.count > 1 {
                first.parts = ordered.flatMap { [$0.1.path] + $0.1.parts }
                first.size = ordered.reduce(0) { $0 + $1.1.size }
                first.discCount = ordered.count
            }
            first.title = GameNaming.parse(GameNaming.disc(SharePath.stem(first.path))?.base ?? first.title).title
            merged.append(first)
        }
        result.games = merged.sorted { ($0.console.channel, $0.title.lowercased(), $0.path) < ($1.console.channel, $1.title.lowercased(), $1.path) }
        return result
    }
}

public enum CueSheet {
    /// The file names a cue sheet refers to.
    public static func files(_ text: String) -> [String] {
        var out: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.uppercased().hasPrefix("FILE") else { continue }
            if let a = trimmed.firstIndex(of: "\""), let b = trimmed[trimmed.index(after: a)...].firstIndex(of: "\"") {
                out.append(String(trimmed[trimmed.index(after: a)..<b]))
            } else {
                let fields = trimmed.split(separator: " ")
                if fields.count >= 2 { out.append(String(fields[1])) }
            }
        }
        return out
    }
}

/// Small reads that tell a PlayStation disc from a GameCube one, and pull out a GameCube game's ID.
public enum DiscSniffer {
    static let gameCubeMagic: [UInt8] = [0xC2, 0x33, 0x9F, 0x3D]

    public static func console(of entry: ShareEntry, on share: ShareClient) async throws -> Console? {
        let head = try await share.read(entry.path, offset: 0, length: 0x60)
        if head.count >= 0x20, Array(head[0x1C..<0x20]) == gameCubeMagic { return .gamecube }
        // ISO 9660 system identifier, for 2048-byte and raw 2352-byte sectors.
        for offset in [0x8008, 0x9320, 0x9328] as [Int64] where entry.size > offset + 16 {
            let id = try await share.read(entry.path, offset: offset, length: 11)
            if String(decoding: id, as: UTF8.self) == "PLAYSTATION" { return .ps1 }
        }
        return nil
    }

    /// The six-character game ID of a GameCube image ("GZLE01"), for .iso, .gcm, .ciso, .rvz and .wia.
    public static func gameCubeID(of path: String, on share: ShareClient) async throws -> String? {
        let ext = SharePath.ext(path)
        let offset: Int64
        switch ext {
        case "iso", "gcm": offset = 0
        case "ciso": offset = 0x8000
        case "rvz", "wia": offset = 0x58
        default: return nil
        }
        let data = try await share.read(path, offset: offset, length: 6)
        guard data.count == 6, data.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) }) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Reads what a cartridge image says about itself.
public enum CartridgeInfo {
    /// CRC32 the way the name databases count it: without the iNES header or an SNES copier header, and with
    /// Nintendo 64 images put back into their native byte order.
    public static func checksum(_ data: Data, console: Console) -> String {
        switch console {
        case .nes:
            let hasHeader = data.count > 16 && data.prefix(4) == Data([0x4E, 0x45, 0x53, 0x1A])
            return CRC32.hex(CRC32.checksum(data, from: hasHeader ? 16 : 0))
        case .snes:
            return CRC32.hex(CRC32.checksum(data, from: data.count % 1024 == 512 ? 512 : 0))
        case .n64:
            return CRC32.hex(CRC32.checksum(n64BigEndian(data)))
        default:
            return CRC32.hex(CRC32.checksum(data))
        }
    }

    /// .v64 (byte-swapped) and .n64 (little-endian) images converted to .z64 order. Cores want this too.
    public static func n64BigEndian(_ data: Data) -> Data {
        guard data.count >= 4 else { return data }
        let magic = [UInt8](data.prefix(4))
        var out = [UInt8](data)
        let even = out.count & ~3
        if magic == [0x37, 0x80, 0x40, 0x12] {
            for i in stride(from: 0, to: even, by: 2) { out.swapAt(i, i + 1) }
        } else if magic == [0x40, 0x12, 0x37, 0x80] {
            for i in stride(from: 0, to: even, by: 4) { out.swapAt(i, i + 3); out.swapAt(i + 1, i + 2) }
        } else {
            return data
        }
        return Data(out)
    }

    /// The four-character cartridge ID of a Nintendo 64 game ("NSME"), from a big-endian image.
    public static func n64ID(_ data: Data) -> String? {
        let d = n64BigEndian(data)
        guard d.count >= 0x40 else { return nil }
        let id = d.subdata(in: 0x3B..<0x3F)
        guard id.allSatisfy({ $0 >= 48 && $0 <= 90 }) else { return nil }
        return String(decoding: id, as: UTF8.self)
    }

    /// Game Boy cartridges say whether they are for the Color. Used when a .gb file is really a Color game.
    public static func isGameBoyColor(_ data: Data) -> Bool {
        data.count > 0x143 && (data[0x143] & 0x80) != 0
    }
}
