# The speed test (Phase 0)

The first build exists to answer one question on a real A15 Apple TV 4K: which consoles hold full speed without JIT?

## How to run it

1. Settings, **Speed readout while playing**, On. (It is also in every game's pause menu.)
2. Play each test game for five minutes: two Nintendo 64, two PlayStation, and your ten GameCube games once
   GameCube is in a build.
3. Quit each game from the pause menu. Its numbers are added to `Snow Day/reports/speed-report.txt` on the share.
4. For PlayStation and Nintendo 64, switch emulator or renderer in Settings and play the same game again; each
   run is its own line.
5. Send the report file back as it is.

## What the report says

| Column | Meaning |
|---|---|
| Speed | Emulated time against real time. 100% is full speed |
| FPS | Distinct pictures shown per second. A game can be at 100% speed and still show half its frames |
| 1% low | The frame rate of the slowest 1% of frames: this is what stutter looks like in numbers |
| Room | How fast the emulator could go with nothing holding it back, from the time it spends per frame. Under 100% means it can't keep up; 150% means comfortable headroom |
| Mem MB | Peak memory as tvOS counts it. tvOS ends the app above 2 GB |
| Heat | The hottest state the Apple TV reported |

A game **holds full speed** when speed is 99% or more and the 1% low is at least four fifths of the console's
frame rate. The GameCube line at the bottom counts games that did so for four minutes or more.

## GameCube

The plain truth before any numbers: **expect GameCube to be marginal on this Apple TV.** Apple TV has no way to
enable JIT, so Dolphin runs its cached interpreter. The iCube project, which has done the most work on exactly
this, measured The Wind Waker's opening at about 60% of full speed and Chibi-Robo at about 50% on an iPhone 16
Pro Max with honest settings (September 2026, `docs/superpowers/plans/2026-09-17-jitless-perf-plan.md` in their
repository). An A15 is slower than that phone. iCube's own guide says lighter GameCube titles are playable on a
recent device and that slow games without JIT are the interpreter working as intended.

The rule stands as agreed: five or more of ten games at full speed makes GameCube a full feature, one to four
ships it marked experimental, none leaves it out. The report decides, not this paragraph.

v0.1.0 measures GameCube with libretro's build of Dolphin, which runs in the same host as the other consoles,
cached interpreter forced, no fastmem, native resolution. It is the same emulator as iCube's, built by a different
project, so treat its numbers as a close estimate. Pick it under Settings, GameCube emulator, if it isn't already
chosen. It draws through OpenGL ES by default; the software renderer is there as a fallback and will be slow.
The iCube engine replaces it once its adapter is written.

## Nintendo 64 and PlayStation

- **Nintendo 64** runs Mupen64Plus-Next with its cached interpreter. GLideN64 draws through OpenGL ES 3, which
  tvOS still ships but has deprecated. ParaLLEl-RDP needs Vulkan, which on tvOS means MoltenVK; that path is not
  built yet, so the first report can only cover GLideN64.
- **PlayStation** can be compared today with software rendering: SwanStation, Beetle PSX HW and PCSX ReARMed.
  SwanStation's OpenGL ES renderer is selectable but untested.
