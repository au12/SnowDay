# Emulator cores and licences

Snow Day is GPL-3.0. Every piece below is compatible with it.

| Console | Core | Licence | Source | Pinned commit |
|---|---|---|---|---|
| NES | Mesen | GPL-3.0 | [libretro/Mesen](https://github.com/libretro/Mesen) | `db07fcf` |
| Super NES | bsnes | GPL-3.0-or-later | [libretro/bsnes-libretro](https://github.com/libretro/bsnes-libretro) | `f9344df` |
| Game Boy, Color | SameBoy | MIT (Expat) | [LIJI32/SameBoy](https://github.com/LIJI32/SameBoy) | `ea667ad` |
| Game Boy Advance | mGBA | MPL-2.0 | [libretro/mgba](https://github.com/libretro/mgba) | `0756cfb` |
| PlayStation | SwanStation | GPL-3.0 | [libretro/swanstation](https://github.com/libretro/swanstation) | `c79458a` |
| PlayStation | Beetle PSX HW | GPL-2.0-or-later | [libretro/beetle-psx-libretro](https://github.com/libretro/beetle-psx-libretro) | `9981124` |
| PlayStation | PCSX ReARMed | GPL-2.0-or-later | [libretro/pcsx_rearmed](https://github.com/libretro/pcsx_rearmed) | `e18c574` |
| Nintendo 64 | Mupen64Plus-Next (GLideN64, ParaLLEl-RDP) | GPL-2.0-or-later (ParaLLEl-RDP is MIT) | [libretro/mupen64plus-libretro-nx](https://github.com/libretro/mupen64plus-libretro-nx) | `8623e49` |
| GameCube | Dolphin, iCube build (not yet included) | GPL-2.0-or-later | [Provenance-Emu/iCube](https://github.com/Provenance-Emu/iCube) | core `eda0a2cf4a` |
| GameCube (speed test only) | Dolphin, libretro build | GPL-2.0-or-later | [libretro/dolphin](https://github.com/libretro/dolphin) | `255dd77` |

Also included:

| Piece | Licence | Notes |
|---|---|---|
| [AMSMB2](https://github.com/amosavian/AMSMB2) 4.0.3 with libsmb2 | LGPL-2.1 | Linked as a dynamic library, as the licence asks |
| LZMA SDK 7z decoder (from 7-Zip 26.06) | Public domain | `Packages/RetroKit/Sources/CSevenZip/lzma` |
| libretro API header | MIT | `Packages/RetroKit/Sources/CRetroHost/include/libretro.h` |
| Press Start 2P | SIL Open Font License 1.1 | `App/Resources/Fonts` |

Not used, on purpose: **DuckStation** (no tvOS or embeddable build, and its licence forbids sharing a modified
one), **Snes9x** (non-commercial licence, incompatible with the GPL), **Angrylion** (too slow to be worth it).

## Where the binaries come from

`Cores/cores.lock` lists each core's source repository, a pinned commit and its file on the libretro buildbot.

- **v0.1.0 used the buildbot's nightly builds** (`scripts/fetch-cores.sh`) for its first test.
- **Since then, cores are built from source** at the pinned commits (`scripts/build-cores.sh`, run by
  `cores.yml`, one job per core). All eight build for Apple TV with Xcode 27.1, each with a tvOS 17 floor. A few
  need a small prepare step in `Cores/patches/`: SameBoy assembles its own boot ROMs first (with RGBDS), and
  Mupen64Plus-Next's bundled libpng and zlib get one line each taken out that mistakes the tvOS SDK for classic
  Mac OS. The Apple TV build uses these, and falls back to the buildbot only for a core that didn't build and
  for the GameCube stand-in. `cores.json` inside the app records where each one came from and its SHA-256.

### The GameCube stand-in

The GameCube engine meant to ship is iCube's build of Dolphin, which needs its own adapter. That adapter isn't
written. So that the first speed report can still answer the GameCube question, v0.1.0 carries libretro's build
of Dolphin, which runs in the same host as the other consoles. Both are Dolphin running its cached interpreter,
so their speed should be close, but they are not the same build: treat the stand-in's numbers as a good estimate,
not the final word. It shows in the app as "Dolphin (libretro build, speed test)".

The app never downloads a core. Everything it can run is inside the signed bundle.

## What is never in the repository or the build

ROMs, BIOS files and game art. The tests use a hand-written NES program of a few dozen bytes.
