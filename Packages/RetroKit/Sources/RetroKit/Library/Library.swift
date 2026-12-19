import Foundation

/// What the app remembers about one game beyond the file itself.
public struct GameRecord: Codable, Hashable, Sendable {
    public var favorite = false
    public var lastPlayed: Date?
    public var secondsPlayed: Double = 0
    /// Per-game option overrides chosen in the pause menu (core option key → value).
    public var options: [String: String] = [:]
    public var filter: String?
    public init() {}
}

/// The library: every game found on the share plus what has been played. The share holds the real copy
/// (library/index.json); a local copy only makes the app open quickly.
public struct Library: Codable, Sendable, Equatable {
    public var games: [GameFile] = []
    public var records: [String: GameRecord] = [:]
    public var scanned: Date?
    public var version = 1

    public init() {}

    public func game(_ id: String) -> GameFile? { games.first { $0.id == id } }
    public func record(_ id: String) -> GameRecord { records[id] ?? GameRecord() }

    public func games(for console: Console) -> [GameFile] { games.filter { $0.console == console } }

    public var consolesWithGames: [Console] {
        let present = Set(games.map { $0.console })
        return Console.allCases.filter { present.contains($0) }
    }

    public func recents(limit: Int = 12) -> [GameFile] {
        games.compactMap { g -> (GameFile, Date)? in records[g.id]?.lastPlayed.map { (g, $0) } }
            .sorted { $0.1 > $1.1 }.prefix(limit).map { $0.0 }
    }

    public var lastPlayed: GameFile? { recents(limit: 1).first }

    public func favorites() -> [GameFile] {
        games.filter { records[$0.id]?.favorite == true }
    }

    public mutating func markPlayed(_ id: String, at date: Date = Date(), seconds: Double = 0) {
        var r = record(id)
        r.lastPlayed = date
        r.secondsPlayed += seconds
        records[id] = r
    }

    public mutating func toggleFavorite(_ id: String) {
        var r = record(id)
        r.favorite.toggle()
        records[id] = r
    }

    /// Replaces the game list after a scan. Records (favourites, play time) are kept, including for games that
    /// have gone missing: the share may only be partly mounted, and they cost nothing to keep.
    public mutating func apply(scan: [GameFile], at date: Date = Date()) {
        let known = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        games = scan.map { fresh in
            var g = fresh
            if let old = known[fresh.id], old.size == fresh.size {
                g.checksum = old.checksum
                g.serial = old.serial
            }
            return g
        }
        scanned = date
    }

    /// Search that forgives case, accents, punctuation and a typo or two.
    public func search(_ query: String, limit: Int = 40) -> [GameFile] {
        let q = Library.fold(query)
        guard !q.isEmpty else { return [] }
        var scored: [(Int, GameFile)] = []
        for game in games {
            let t = Library.fold(game.title)
            var score: Int?
            if t.hasPrefix(q) { score = 0 }
            else if t.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { score = 1 }
            else if t.contains(q) { score = 2 }
            else if q.count >= 4 {
                let best = t.split(separator: " ").map { Library.distance(String($0.prefix(q.count + 1)), q) }.min() ?? 99
                let whole = Library.distance(String(t.prefix(q.count + 1)), q)
                let d = min(best, whole)
                if d <= (q.count >= 7 ? 2 : 1) { score = 3 + d }
            }
            if let score { scored.append((score, game)) }
        }
        return scored.sorted { ($0.0, $0.1.title.lowercased()) < ($1.0, $1.1.title.lowercased()) }.prefix(limit).map { $0.1 }
    }

    static func fold(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        var out = ""
        for ch in folded {
            if ch.isLetter || ch.isNumber { out.append(ch) } else if !out.hasSuffix(" ") { out.append(" ") }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Edit distance where swapping two neighbouring letters counts once ("mraio" is one slip from "mario").
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var d = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count {
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[x.count][y.count]
    }

    public static let key = SaveKey(folder: "library", name: "index.json")

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> Library {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Library.self, from: data)
    }
}
