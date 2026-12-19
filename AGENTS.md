# Snow Day: rules for this repository

Adam's playbook (the `app-playbook` skill) holds the rules for every app. This file holds what is particular to
Snow Day and wins over the playbook here.

## The one goal

The best way to play NES, Super NES, Game Boy, Game Boy Color, Game Boy Advance, PlayStation, Nintendo 64 and
GameCube on an Apple TV, from an SMB share on a home server. It should beat RetroArch on setup, library, saves and
menus. Fun and retro, clean and uncluttered.

Out of scope: other consoles, netplay, downloading cores, hosting or finding ROMs, exposing every core option.

## Settled decisions. Don't reopen without a hard blocker, and say so if you hit one

1. **Reuse emulators, never write one.** NES Mesen. SNES bsnes. GB and GBC SameBoy. GBA mGBA. PS1: SwanStation
   against Beetle PSX HW, winner by measurement, PCSX ReARMed as the fallback. N64: Mupen64Plus-Next with the
   cached interpreter; GLideN64 against ParaLLEl-RDP by measurement; never Angrylion. GameCube: the Dolphin fork in
   Provenance-Emu/iCube (prebuilt `PVlibDolphin.xcframework`). Never DuckStation itself, never Snes9x.
2. **One app, two engines, one interface.** A small libretro host runs seven consoles; a separate adapter runs Dolphin.
3. **Native.** Swift and SwiftUI, C for the host, Metal for output, GameController for input, XcodeGen for the
   project. tvOS 17 minimum, current SDK, scene-based life cycle (the SwiftUI `App`).
4. **No JIT.** Every core is built and configured to run without executable memory. The host answers
   `GET_JIT_CAPABLE` with false; each core's interpreter is forced in `CoreCatalog`.
5. **Cores are separate signed frameworks inside the app, one loaded at a time. Never download code.** Buildbot
   cores are for the first speed test only; after that, build from source at the commits in `Cores/cores.lock`.
6. **Stay well under 2 GB of memory.** Cartridge games load into memory; GameCube discs stream from storage.
7. **SMB through AMSMB2 4.x, behind `ShareClient`,** linked dynamically. RetroArch's `net_smb2.c` is the backup.
8. **GPL-3.0, public.** No ROMs, BIOS files or game art in the repository or the build. Every core's licence is
   listed in `docs/cores.md` and in the app.

## Things learned the hard way

- **Guest sign-in fails on SMB 3.1.1.** libsmb2 signs the tree connect even on a guest session, which has no key,
  and Samba refuses it. Capping the server at SMB 3.0.2 makes it work. The app asks for a user name instead.
- **AMSMB2 4.0.3 doesn't compile with Swift 6.2.3 on Linux** (`Stream.swift`, sendability). It compiles with 6.1.
  The Linux test job is pinned to `swift:6.1`. If Xcode's compiler ever rejects it too, that is the hard blocker
  that moves SMB to the backup.
- **bsnes only loads a game from a file path.** Super NES games get a small copy in the session folder. Mesen
  takes memory only through `GET_GAME_INFO_EXT`, which the host implements.
- **Cores expect `retro_set_environment`, then `retro_init`, then the other callbacks.** Mesen crashes otherwise.
- **`Process.waitUntilExit` can hang on Linux inside a concurrency thread.** Tests use `system()`.
- **libsmb2 reports several failures as "operation not permitted".** `SMBShareClient` checks whether the server
  answers on its port to tell "away" from "refused".

- **A nested view named `Body` inside a `ButtonStyle` breaks the build:** it collides with the protocol's own
  `Body`. Call it something else.
- **Every public type the app constructs needs a `public init`** in RetroKit. Linux tests don't catch a missing one.
- **`Cores/cores.lock` is read by shell scripts.** No `xargs` on its lines: an apostrophe in a comment stops it.
- **A cancelled Actions job can lose its whole log.** Anything that might hang (the simulator) gets a time limit
  inside the script instead, so the step ends on its own and the log survives.
- **GameCube has a stand-in.** `dolphin_libretro` is in the catalog only so the first speed report has GameCube
  numbers. Decision 1 stands: the engine that ships is iCube's. Remove the stand-in when the adapter exists.

- **Cores built from source need `TVOS_DEPLOYMENT_TARGET=17.0`.** Makefiles that pass no minimum-version flag
  otherwise get the SDK's (27.0). Tools a prepare step builds for the Mac must not see it.
- **thumbnails.libretro.com stopped serving files.** Box art comes from the libretro-thumbnails repositories on
  raw.githubusercontent.com.

## Layout

| Path | What |
|---|---|
| `Packages/RetroKit` | Everything that isn't Apple-only: shares, saves, sessions, library, the libretro host. Builds and tests on Linux |
| `Packages/RetroKit/Sources/CRetroHost` | The libretro host in plain C |
| `App/Sources` | The tvOS app: model, player, interface |
| `Cores/cores.lock` | Each core's source, pinned commit and buildbot file |
| `scripts/` | Core fetching, building and packaging, the Samba test server, the simulator run, the brand generator |

## Rules for work here

- **Words in the interface are plain.** Quit says Quit. The snow theme is in the look, never in the labels.
- **No system button styles.** Every control uses `FlatButtonStyle` or a sibling, so nothing picks up glass.
- **A save must never be lost.** Any change to `SaveVault` needs a test that breaks the connection at the new step.
- **Say what was tested where.** CI and the simulator are not an Apple TV. The README's "What works today" table
  is the record; keep it honest.
- **The simulator run** (`screens.yml`, started by hand) builds Mesen from source, launches the app against a
  pretend share and pushes pictures, the app log and the speed report to the `app-screens` branch. The demo mode
  it uses (`-SnowDayDemo`) exists only in simulator builds.
- **Tests:** `cd Packages/RetroKit && swift test` (Swift 6.1). Set the variables printed by
  `scripts/samba-test-server.sh start` to include the Samba tests, and `LIBRETRO_CORES_DIR` for the core tests.

## Release steps

Per the playbook: one commit on `main` that bumps `VERSION`, adds the `CHANGELOG.md` section, updates `ROADMAP.md`
and the docs. CI tests, builds the app, uploads to TestFlight and makes the tag and the GitHub release with the
unsigned `.ipa`. The TestFlight build is rebuilt on the 3rd of each month so it never expires.

## Open decisions that are Adam's

- GameCube's status, from the speed test: five or more of his ten games at full speed means a full feature, one to
  four means experimental, none means it is left out.
- The PlayStation default and the Nintendo 64 renderer, from the same report.
- The order of the Phase 5 list.
