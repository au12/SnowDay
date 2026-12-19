import Foundation

/// An emulator the app ships. All but Dolphin are libretro cores loaded from their own framework.
public struct CoreDescriptor: Codable, Sendable, Hashable, Identifiable {
    public enum Engine: String, Codable, Sendable { case libretro, dolphin }
    public enum Video: String, Codable, Sendable { case software, gles, vulkan, metal }

    public var id: String
    public var name: String
    public var engine: Engine
    /// Framework name inside the app, without ".framework".
    public var framework: String
    public var consoles: [Console]
    public var license: String
    public var source: String
    /// Options every game gets. These are what keep the core away from JIT and executable memory.
    public var baseOptions: [String: String]
    /// Named renderer choices: label → (how the picture reaches the screen, option overrides).
    public var renderers: [Renderer]

    public struct Renderer: Codable, Sendable, Hashable {
        public var id: String
        public var name: String
        public var video: Video
        public var options: [String: String]
    }
}

public struct BIOSFile: Sendable, Hashable {
    public var name: String
    public var md5: [String]
    public var what: String
    public var required: Bool
}

public enum CoreCatalog {
    public static let mesen = CoreDescriptor(
        id: "mesen", name: "Mesen", engine: .libretro, framework: "mesen_libretro", consoles: [.nes],
        license: "GPL-3.0", source: "https://github.com/libretro/Mesen", baseOptions: [:],
        renderers: [.init(id: "software", name: "Standard", video: .software, options: [:])])

    public static let bsnes = CoreDescriptor(
        id: "bsnes", name: "bsnes", engine: .libretro, framework: "bsnes_libretro", consoles: [.snes],
        license: "GPL-3.0-or-later", source: "https://github.com/libretro/bsnes-libretro", baseOptions: [:],
        renderers: [.init(id: "software", name: "Standard", video: .software, options: [:])])

    public static let sameboy = CoreDescriptor(
        id: "sameboy", name: "SameBoy", engine: .libretro, framework: "sameboy_libretro", consoles: [.gb, .gbc],
        license: "MIT (Expat)", source: "https://github.com/LIJI32/SameBoy", baseOptions: [:],
        renderers: [.init(id: "software", name: "Standard", video: .software, options: [:])])

    public static let mgba = CoreDescriptor(
        id: "mgba", name: "mGBA", engine: .libretro, framework: "mgba_libretro", consoles: [.gba],
        license: "MPL-2.0", source: "https://github.com/libretro/mgba", baseOptions: [:],
        renderers: [.init(id: "software", name: "Standard", video: .software, options: [:])])

    public static let swanstation = CoreDescriptor(
        id: "swanstation", name: "SwanStation", engine: .libretro, framework: "swanstation_libretro", consoles: [.ps1],
        license: "GPL-3.0", source: "https://github.com/libretro/swanstation",
        baseOptions: ["swanstation_CPU_ExecutionMode": "CachedInterpreter", "swanstation_CPU_FastmemMode": "LUT",
                      "swanstation_CDROM_LoadImageToRAM": "false"],
        renderers: [.init(id: "software", name: "Software", video: .software, options: ["swanstation_GPU_Renderer": "Software"]),
                    .init(id: "gles", name: "OpenGL ES", video: .gles, options: ["swanstation_GPU_Renderer": "OpenGL"]),
                    .init(id: "vulkan", name: "Vulkan", video: .vulkan, options: ["swanstation_GPU_Renderer": "Vulkan"])])

    public static let beetlePSX = CoreDescriptor(
        id: "beetle-psx-hw", name: "Beetle PSX HW", engine: .libretro, framework: "mednafen_psx_hw_libretro", consoles: [.ps1],
        license: "GPL-2.0-or-later", source: "https://github.com/libretro/beetle-psx-libretro",
        baseOptions: ["beetle_psx_hw_cpu_dynarec": "disabled", "beetle_psx_hw_cd_access_method": "sync"],
        renderers: [.init(id: "software", name: "Software", video: .software, options: ["beetle_psx_hw_renderer": "software"]),
                    .init(id: "vulkan", name: "Vulkan", video: .vulkan, options: ["beetle_psx_hw_renderer": "hardware_vk"])])

    public static let pcsxRearmed = CoreDescriptor(
        id: "pcsx-rearmed", name: "PCSX ReARMed", engine: .libretro, framework: "pcsx_rearmed_libretro", consoles: [.ps1],
        license: "GPL-2.0-or-later", source: "https://github.com/libretro/pcsx_rearmed",
        baseOptions: ["pcsx_rearmed_drc": "disabled"],
        renderers: [.init(id: "software", name: "Software", video: .software, options: [:])])

    public static let mupen = CoreDescriptor(
        id: "mupen64plus-next", name: "Mupen64Plus-Next", engine: .libretro, framework: "mupen64plus_next_libretro", consoles: [.n64],
        license: "GPL-2.0-or-later", source: "https://github.com/libretro/mupen64plus-libretro-nx",
        baseOptions: ["mupen64plus-cpucore": "cached_interpreter"],
        renderers: [.init(id: "gliden64", name: "GLideN64", video: .gles,
                          options: ["mupen64plus-rdp-plugin": "gliden64", "mupen64plus-rsp-plugin": "hle"]),
                    .init(id: "parallel", name: "ParaLLEl-RDP", video: .vulkan,
                          options: ["mupen64plus-rdp-plugin": "parallel", "mupen64plus-rsp-plugin": "parallel"])])

    public static let dolphin = CoreDescriptor(
        id: "dolphin", name: "Dolphin (iCube build)", engine: .dolphin, framework: "PVlibDolphin", consoles: [.gamecube],
        license: "GPL-2.0-or-later", source: "https://github.com/Provenance-Emu/iCube",
        baseOptions: ["cpu": "cached-interpreter"],
        renderers: [.init(id: "metal", name: "Metal", video: .metal, options: [:])])

    /// For the speed test only. The GameCube engine that is meant to ship is the iCube build above, which needs its
    /// own adapter. Until that exists, libretro's build of Dolphin runs in the host the other consoles use, so the
    /// speed report can have GameCube numbers. It turns its own recompiler off when the host says there is no JIT;
    /// the options below say the same thing outright and keep it from reserving a 12 GB address range.
    public static let dolphinLibretro = CoreDescriptor(
        id: "dolphin-libretro", name: "Dolphin (libretro build, speed test)", engine: .libretro, framework: "dolphin_libretro",
        consoles: [.gamecube], license: "GPL-2.0-or-later", source: "https://github.com/libretro/dolphin",
        baseOptions: ["dolphin_cpu_core": "5", "dolphin_dsp_jit": "disabled", "dolphin_fastmem": "disabled",
                      "dolphin_fastmem_arena": "disabled", "dolphin_efb_scale": "1", "dolphin_osd_enabled": "disabled"],
        renderers: [.init(id: "gles", name: "OpenGL ES", video: .gles, options: ["dolphin_renderer": "Hardware"]),
                    .init(id: "software", name: "Software", video: .software, options: ["dolphin_renderer": "Software"])])

    public static let all: [CoreDescriptor] = [mesen, bsnes, sameboy, mgba, swanstation, beetlePSX, pcsxRearmed, mupen, dolphinLibretro, dolphin]

    /// Cores for a console, first choice first. Phase 0's numbers decide the order for PS1 and the renderer for N64.
    public static func cores(for console: Console) -> [CoreDescriptor] {
        all.filter { $0.consoles.contains(console) }
    }

    public static func core(_ id: String) -> CoreDescriptor? { all.first { $0.id == id } }

    /// BIOS files by console. PlayStation needs one; the handhelds work without.
    public static func bios(for console: Console) -> [BIOSFile] {
        switch console {
        case .ps1:
            return [
                BIOSFile(name: "scph5501.bin", md5: ["490f666e1afb15b7362b406ed1cea246"], what: "PlayStation BIOS for games from the Americas", required: true),
                BIOSFile(name: "scph5500.bin", md5: ["8dd7d5296a650fac7319bce665a6a53c"], what: "PlayStation BIOS for games from Japan", required: false),
                BIOSFile(name: "scph5502.bin", md5: ["32736f17079d0b2b7024407c39bd3050"], what: "PlayStation BIOS for games from Europe", required: false),
            ]
        case .gba:
            return [BIOSFile(name: "gba_bios.bin", md5: ["a860e8c0b6d573d191e4ec7db1b1e4f6"], what: "Game Boy Advance BIOS (optional: only adds the start-up logo)", required: false)]
        default:
            return []
        }
    }

    /// Folder on the share, under the app's own folder, where BIOS files go.
    public static let biosFolder = "bios"

    public struct BIOSCheck: Sendable, Equatable {
        public var missing: [String] = []
        public var wrong: [String] = []
        public var found: [String] = []
        public var ok: Bool { missing.isEmpty && wrong.isEmpty }
    }

    /// Looks for a console's BIOS files and says in plain words what to do about any that are missing.
    public static func checkBIOS(for console: Console, on share: ShareClient, appFolder: String) async -> (check: BIOSCheck, message: String?) {
        var check = BIOSCheck()
        let folder = SharePath.join(appFolder, biosFolder)
        let listing = (try? await share.listIfPresent(folder)) ?? []
        for file in bios(for: console) {
            guard let entry = listing.first(where: { $0.name.lowercased() == file.name.lowercased() }) else {
                if file.required { check.missing.append(file.name) }
                continue
            }
            if entry.size <= 4 << 20, let data = try? await share.readAll(entry.path), !file.md5.contains(MD5.hex(data)) {
                check.wrong.append(file.name)
            } else {
                check.found.append(file.name)
            }
        }
        if check.ok { return (check, nil) }
        var lines: [String] = []
        if !check.missing.isEmpty {
            lines.append("\(console.name) games need a BIOS file that isn't on your share: \(check.missing.joined(separator: ", ")).")
            lines.append("Copy it into the \"\(folder)\" folder on the share, then try again.")
        }
        if !check.wrong.isEmpty {
            lines.append("\(check.wrong.joined(separator: ", ")) is in \"\(folder)\" but isn't the file the emulator expects. It may be a different version or a damaged copy.")
        }
        lines.append("The app can't supply BIOS files; they come from your own console.")
        return (check, lines.joined(separator: " "))
    }
}
