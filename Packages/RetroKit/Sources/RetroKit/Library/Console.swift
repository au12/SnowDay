import Foundation

/// The eight consoles the app plays. Nothing else is in scope.
public enum Console: String, Codable, CaseIterable, Sendable, Hashable {
    case nes, snes, gb, gbc, gba, ps1, n64, gamecube

    public var name: String {
        switch self {
        case .nes: return "NES"
        case .snes: return "Super NES"
        case .gb: return "Game Boy"
        case .gbc: return "Game Boy Color"
        case .gba: return "Game Boy Advance"
        case .ps1: return "PlayStation"
        case .n64: return "Nintendo 64"
        case .gamecube: return "GameCube"
        }
    }

    /// Short label for pixel-type headings.
    public var short: String {
        switch self {
        case .nes: return "NES"
        case .snes: return "SNES"
        case .gb: return "GB"
        case .gbc: return "GBC"
        case .gba: return "GBA"
        case .ps1: return "PS1"
        case .n64: return "N64"
        case .gamecube: return "GCN"
        }
    }

    /// Channel number for the flicker between consoles.
    public var channel: Int { Console.allCases.firstIndex(of: self)! + 2 }

    /// One accent colour per console, as 0xRRGGBB. All readable on near-black.
    public var accent: UInt32 {
        switch self {
        case .nes: return 0xFF6B6F
        case .snes: return 0xF06CA8
        case .gb: return 0xA9C23F
        case .gbc: return 0xF5C542
        case .gba: return 0x7BA4F7
        case .ps1: return 0xC5CBD3
        case .n64: return 0x2FBF8F
        case .gamecube: return 0x9D93F5
        }
    }

    /// Games small enough to load whole into memory, straight from the share.
    public var loadsIntoMemory: Bool {
        switch self {
        case .ps1, .gamecube: return false
        default: return true
        }
    }

    public var usesDiscs: Bool { !loadsIntoMemory }

    /// Rewind is offered where a state is small and quick to take.
    public var supportsRewind: Bool {
        switch self {
        case .nes, .snes, .gb, .gbc, .gba: return true
        default: return false
        }
    }

    public var maxPlayers: Int {
        switch self {
        case .gb, .gbc, .gba: return 1
        case .nes, .ps1: return 2
        case .snes: return 2
        case .n64, .gamecube: return 4
        }
    }

    /// Native picture shape, for the "correct aspect ratio" setting.
    public var aspect: Double {
        switch self {
        case .gb, .gbc: return 10.0 / 9.0
        case .gba: return 3.0 / 2.0
        default: return 4.0 / 3.0
        }
    }

    public var isHandheld: Bool { self == .gb || self == .gbc || self == .gba }

    /// File extensions that can only belong to this console.
    var ownExtensions: [String] {
        switch self {
        case .nes: return ["nes", "unf", "unif"]
        case .snes: return ["sfc", "smc", "swc", "fig"]
        case .gb: return ["gb", "sgb"]
        case .gbc: return ["gbc"]
        case .gba: return ["gba", "agb"]
        case .n64: return ["z64", "n64", "v64"]
        case .ps1: return ["cue", "pbp", "ecm", "m3u"]
        case .gamecube: return ["gcm", "rvz", "gcz", "ciso", "wia"]
        }
    }

    /// Folder names people use for each console, lower case, used when the extension alone can't say.
    var folderHints: [String] {
        switch self {
        case .nes: return ["nes", "famicom", "nintendo entertainment system"]
        case .snes: return ["snes", "super nintendo", "super nes", "sfc", "super famicom"]
        case .gb: return ["gb", "game boy", "gameboy"]
        case .gbc: return ["gbc", "game boy color", "gameboy color"]
        case .gba: return ["gba", "game boy advance", "gameboy advance"]
        case .n64: return ["n64", "nintendo 64", "nintendo64"]
        case .ps1: return ["ps1", "psx", "psone", "playstation", "playstation 1", "sony playstation"]
        case .gamecube: return ["gamecube", "gc", "gcn", "ngc", "nintendo gamecube"]
        }
    }
}
