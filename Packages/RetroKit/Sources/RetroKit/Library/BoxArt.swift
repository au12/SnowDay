// Snow Day: box art. Looked up by the game's file name in libretro's thumbnail collection, kept on the Apple TV and
// copied to the share so a wiped cache doesn't mean downloading it all again. Art is never in the app or the repo.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum BoxArt {
    /// libretro's thumbnail collection, one GitHub repository per console. (thumbnails.libretro.com stopped serving
    /// files in December 2026; the repositories are the source it was built from.)
    public static let server = URL(string: "https://raw.githubusercontent.com/libretro-thumbnails")!

    /// The repository for a console: its folder name with spaces as underscores.
    public static func repository(for console: Console) -> String {
        system(for: console).replacingOccurrences(of: " ", with: "_")
    }

    /// The thumbnail server's folder for each console.
    public static func system(for console: Console) -> String {
        switch console {
        case .nes: return "Nintendo - Nintendo Entertainment System"
        case .snes: return "Nintendo - Super Nintendo Entertainment System"
        case .gb: return "Nintendo - Game Boy"
        case .gbc: return "Nintendo - Game Boy Color"
        case .gba: return "Nintendo - Game Boy Advance"
        case .ps1: return "Sony - PlayStation"
        case .n64: return "Nintendo - Nintendo 64"
        case .gamecube: return "Nintendo - GameCube"
        }
    }

    /// The server's own rule: these characters in a name become underscores.
    public static func sanitize(_ name: String) -> String {
        String(name.map { "&*/:`<>?\\|\"".contains($0) ? "_" : $0 })
    }

    /// Names to try, best first. Most collections use No-Intro or Redump names, which are exactly the server's names,
    /// so the file name itself usually hits. After that: without a disc number or dump flags, then the bare title
    /// with the common regions.
    public static func names(for game: GameFile) -> [String] {
        let stem = SharePath.stem(game.path)
        var out: [String] = [stem]
        // "(Disc 1)" and dump flags like "[!]" aren't part of the art's name.
        let withoutDisc = stem.replacingOccurrences(of: #"\s*\((Disc|CD) ?\d+[^)]*\)"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\s*\[[^\]]*\]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        out.append(withoutDisc)
        // "Moss Temple, The" is how the server spells "The Moss Temple".
        var title = game.title
        for article in ["The ", "A ", "An "] where title.hasPrefix(article) {
            title = String(title.dropFirst(article.count)) + ", " + article.trimmingCharacters(in: .whitespaces)
        }
        for region in ["USA", "World", "Europe", "USA, Europe", "Japan"] {
            out.append("\(title) (\(region))")
            // Disc games are filed under each disc's name.
            if game.console.usesDiscs { out.append("\(title) (\(region)) (Disc 1)") }
        }
        var seen = Set<String>()
        return out.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public static func urls(for game: GameFile) -> [URL] {
        names(for: game).map { name in
            server.appendingPathComponent(repository(for: game.console))
                .appendingPathComponent("master")
                .appendingPathComponent("Named_Boxarts")
                .appendingPathComponent(sanitize(name) + ".png")
        }
    }
}

/// Fetches and keeps box art. One instance for the app.
public actor ArtCache {
    public typealias Fetch = @Sendable (URL) async -> Data?

    private let directory: URL
    private let fetch: Fetch
    private let now: @Sendable () -> Date
    private var share: ShareClient?
    private var shareFolder: String
    private var misses: [String: Date]
    private var inFlight: [String: Task<Data?, Never>] = [:]
    /// A game with no art on the server is asked about again after this long.
    public static let retryAfter: TimeInterval = 14 * 24 * 3600

    public init(directory: URL, shareFolder: String = "art", fetch: @escaping Fetch = ArtCache.download, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.fetch = fetch
        self.now = now
        self.shareFolder = shareFolder
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try? Data(contentsOf: directory.appendingPathComponent("misses.json"))
        misses = data.flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
    }

    /// Where art is copied on the share, inside the app's folder there. Nil keeps it on the Apple TV only.
    public func attach(_ share: ShareClient?, folder: String) {
        self.share = share
        self.shareFolder = folder
    }

    private func file(for game: GameFile) -> URL { directory.appendingPathComponent("\(game.id).png") }
    private func sharePath(for game: GameFile) -> String { SharePath.join(shareFolder, "\(game.console.rawValue)/\(game.id).png") }

    /// Art already on the Apple TV, without asking anyone.
    public func cached(_ game: GameFile) -> Data? { try? Data(contentsOf: file(for: game)) }

    /// The game's art: from the Apple TV, then the share, then the thumbnail server. Nil when there is none.
    public func art(for game: GameFile) async -> Data? {
        if let data = cached(game) { return data }
        if let miss = misses[game.id], now().timeIntervalSince(miss) < ArtCache.retryAfter { return nil }
        if let task = inFlight[game.id] { return await task.value }
        let task = Task { await self.find(game) }
        inFlight[game.id] = task
        let data = await task.value
        inFlight[game.id] = nil
        return data
    }

    private func find(_ game: GameFile) async -> Data? {
        if let share, let data = try? await share.readAll(sharePath(for: game)), ArtCache.isPNG(data) {
            try? data.write(to: file(for: game), options: .atomic)
            return data
        }
        for url in BoxArt.urls(for: game) {
            guard let data = await fetch(url), ArtCache.isPNG(data) else { continue }
            try? data.write(to: file(for: game), options: .atomic)
            if let share {
                try? await share.makeDirectory(SharePath.join(shareFolder, game.console.rawValue))
                // Art isn't precious: a plain temporary name and rename is enough.
                let target = sharePath(for: game), part = target + ".part"
                if (try? await share.write(part, data: data)) != nil {
                    try? await share.remove(target)
                    if (try? await share.move(part, to: target)) == nil { try? await share.remove(part) }
                }
            }
            return data
        }
        misses[game.id] = now()
        saveMisses()
        return nil
    }

    /// Forget that a game had no art, so the next look asks the server again.
    public func forgetMisses() {
        misses = [:]
        saveMisses()
    }

    private func saveMisses() {
        if let data = try? JSONEncoder().encode(misses) { try? data.write(to: directory.appendingPathComponent("misses.json"), options: .atomic) }
    }

    static func isPNG(_ data: Data) -> Bool { data.count > 8 && data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) }

    /// The real download: a short timeout, and anything but a 200 counts as no art.
    public static let download: Fetch = { url in
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("SnowDay", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
