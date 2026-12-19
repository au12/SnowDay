// Snow Day: cheat codes, kept per game beside its saves on the share.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public struct Cheat: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// One code, or several joined with "+", exactly as the core reads them.
    public var code: String
    public var enabled: Bool

    public init(id: UUID = UUID(), name: String, code: String, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.code = Cheat.tidy(code)
        self.enabled = enabled
    }

    /// Codes are typed on a TV keyboard: upper-case them, drop spaces, and join several lines with "+".
    public static func tidy(_ code: String) -> String {
        code.uppercased()
            .split(whereSeparator: { $0 == "\n" || $0 == "," || $0 == ";" || $0 == "+" })
            .map { $0.filter { !$0.isWhitespace } }
            .filter { !$0.isEmpty }
            .joined(separator: "+")
    }

    public static let fileName = "cheats.json"

    public static func decode(_ data: Data) -> [Cheat] { (try? JSONDecoder().decode([Cheat].self, from: data)) ?? [] }

    public static func encode(_ cheats: [Cheat]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(cheats)) ?? Data("[]".utf8)
    }
}
