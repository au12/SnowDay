<p align="center"><img src="docs/brand/banner.png" alt="Snow Day" width="820"></p>

# Snow Day

**Your own retro games on Apple TV, straight from a share on your home server.** Eight consoles, one clean
home screen, and saves that live on the server so nothing is lost when tvOS clears the Apple TV.

> **Status: v0.2.0, the speed test.** The share, save, library and emulator-host code is tested (see
> [Testing](docs/testing.md)). The Apple TV app builds, and runs in the tvOS simulator, but **has not yet run on a real Apple TV**. Nothing below is
> a promise until it has. See [what works today](#what-works-today).

<p align="center"><img src="docs/screenshots/tv-home.jpg" alt="The home screen" width="820"></p>

| | |
|---|---|
| ![A console's games](docs/screenshots/tv-console.jpg) | ![The pause menu over a running game](docs/screenshots/tv-pause.jpg) |
| ![Settings](docs/screenshots/tv-settings.jpg) | |

Pictures from the tvOS simulator, against a pretend share of made-up games (`screens.yml`). The covers are drawn
from each game's name until box art is cached. Why the home screen looks like this: [docs/design.md](docs/design.md).

## What it plays

| Console | Emulator | Notes |
|---|---|---|
| NES | Mesen | Loads from memory |
| Super NES | bsnes | Needs a small temporary copy (bsnes only reads files) |
| Game Boy, Game Boy Color | SameBoy | Loads from memory |
| Game Boy Advance | mGBA | Loads from memory |
| PlayStation | SwanStation, Beetle PSX HW or PCSX ReARMed | The speed test picks the default; needs your own BIOS |
| Nintendo 64 | Mupen64Plus-Next (GLideN64) | Cached interpreter, no JIT |
| GameCube | Dolphin | **Speed test only**, through libretro's build. The iCube build comes later. See [the plain truth about GameCube](docs/speed-test.md#gamecube) |

Snow Day writes no emulator of its own. It never uses JIT, never downloads code, and ships no games, BIOS files
or game art. Every emulator's licence is listed in [docs/cores.md](docs/cores.md) and in the app under Settings.

## Why it exists

RetroArch on Apple TV works, but setting it up, finding a game, and trusting its saves all take more effort than
they should. Snow Day aims to beat it on four things:

- **Setup.** Find the server, sign in, pick a folder. That is all of it.
- **Library.** One scan sorts games by console from their file names and folders. Recents, favorites, and search
  that forgives typos.
- **Saves.** The share holds the real copy of every save, with the last five versions kept. See [Saves](docs/saves.md).
- **Menus.** One short settings screen. Anything about one game is in that game's pause menu.

## How a game gets from the share to the screen

- **Cartridge games** (NES, Game Boy, Game Boy Color, Game Boy Advance, Nintendo 64) are read from the share
  straight into memory. No file is written to the Apple TV.
- **Disc games** are copied into a session folder in parallel chunks, with real progress and a Cancel button. The
  copy is checked before the game starts.
- **Quit** backs up the save, then deletes the session folder. **Home** saves a state at once and keeps the folder
  for half an hour. **Every launch** starts by deleting whatever was left behind.
- One setting chooses between "Delete games when I quit" (the default) and "Keep recent games, up to N GB".

More in [docs/architecture.md](docs/architecture.md).

## Install

Snow Day is delivered through TestFlight from your own Apple developer account; it is not on the App Store.
[docs/owner-setup.md](docs/owner-setup.md) has the exact steps: the repository secrets, the App Store Connect
record, and getting the build onto the Apple TV.

## The settings most people change

| Setting | What it does |
|---|---|
| Games | The server, share and folder to look through |
| When I quit a game | Delete the local copy, or keep recent games up to 8, 16 or 32 GB |
| Picture | Sharp pixels, CRT television, Handheld LCD or Smooth |
| Speed readout | Shows speed, frame rate, memory and heat while playing |
| Controllers | Move any button, per console |
| Run-ahead on 2D consoles | Off, 1 or 2 frames, to take out the game's own input lag |
| PlayStation, Nintendo 64 and GameCube emulator | Which emulator and renderer to use |

## What works today

| | Status |
|---|---|
| SMB client, parallel copy, reconnecting | Tested against a real Samba server on Linux, and **from the app in the tvOS simulator**: scan, play and save over SMB |
| Saves: backup, versions, offline queue, conflicts, wiped device | Tested, including over real SMB |
| Library scan, console detection, search | Tested |
| Emulator host (libretro) | Tested on Linux with a hand-written NES program on the real Mesen core |
| Apple TV app, Metal picture, sound, controllers, menus | Builds for Apple TV in CI. Runs in the tvOS simulator: every screen draws, Mesen plays the test program at full speed, saves reach the share. **Never run on an Apple TV** |
| Emulator cores | All eight built from source at pinned commits for Apple TV. Only Mesen has run (simulator and Linux) |
| Nintendo 64 and PlayStation hardware rendering (OpenGL ES) | Written, **never run** |
| ParaLLEl-RDP and other Vulkan renderers | Not built yet |
| GameCube | A stand-in for the speed test only (libretro's Dolphin), **never run**. The real engine, iCube's Dolphin, isn't wired up yet |
| Box art, 7z, button remapping, cheats | Built. The logic is tested on Linux (cheats against the real Mesen core); the screens have been seen in the simulator |
| Run-ahead | Built; has run in the simulator |
| RetroAchievements, Top Shelf, profiles | Not built yet; see the [roadmap](ROADMAP.md) |

## Known limits

- **Guest sign-in doesn't work with current servers.** The SMB library signs a request that guest sessions can't
  sign on SMB 3.1.1, and the server refuses it. Use a user name and password. Details in
  [docs/troubleshooting.md](docs/troubleshooting.md).
- **PlayStation needs a BIOS file** from your own console, in `Snow Day/bios` on the share. The app says which
  file is missing and where it goes.
- 7z archives work for cartridge games (LZMA and LZMA2), not for discs: use .chd or .rvz for those.

## Docs

- [Owner setup](docs/owner-setup.md): what only the repository owner can do, step by step
- [The speed test](docs/speed-test.md): what Phase 0 measures and how to read the report
- [Saves](docs/saves.md): where saves live and how they survive
- [Architecture](docs/architecture.md): how the pieces fit
- [Emulator cores and licences](docs/cores.md)
- [Controllers](docs/controllers.md)
- [Testing](docs/testing.md): what is tested, and where
- [Troubleshooting](docs/troubleshooting.md)
- [Design](docs/design.md) and the [brand](docs/brand)
- [Roadmap](ROADMAP.md) and [changelog](CHANGELOG.md)

## Credits

Snow Day stands on [Mesen](https://github.com/libretro/Mesen), [bsnes](https://github.com/libretro/bsnes-libretro),
[SameBoy](https://github.com/LIJI32/SameBoy), [mGBA](https://github.com/libretro/mgba),
[SwanStation](https://github.com/libretro/swanstation), [Beetle PSX](https://github.com/libretro/beetle-psx-libretro),
[PCSX ReARMed](https://github.com/libretro/pcsx_rearmed),
[Mupen64Plus-Next](https://github.com/libretro/mupen64plus-libretro-nx), the libretro API,
[AMSMB2](https://github.com/amosavian/AMSMB2) and libsmb2, and the Press Start 2P typeface. The no-JIT Dolphin work
it plans to use is [iCube](https://github.com/Provenance-Emu/iCube).

## Licence

GPL-3.0. See [LICENSE](LICENSE). The licences of everything it includes are in [docs/cores.md](docs/cores.md).
