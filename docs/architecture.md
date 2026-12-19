# Architecture

```
SwiftUI interface  ─  AppModel  ─  GameLoader  ─  GameRunner (one thread per game)
                                                     │
                     RetroKit (portable Swift)       ├─ LibretroSession ─ CRetroHost (C) ─ one core framework
                     ShareClient · SaveVault         ├─ Renderer (Metal) · GLVideo (OpenGL ES bridge)
                     SessionStore · Library          ├─ AudioOutput (AVAudioEngine)
                                                     └─ ControllerHub (GameController)
```

## RetroKit

Everything that is not Apple-only lives in `Packages/RetroKit` and builds on Linux, which is where it is tested.

- **`ShareClient`** is the protocol the rest of the app sees: list, stat, ranged read, write, rename, remove.
  `SMBShareClient` implements it with AMSMB2 over a small pool of connections, with a deadline on every request
  and a fresh connection when one drops. `LocalShareClient` is a plain folder, used by tests and the simulator.
- **`Downloader`** reads a file in parallel chunks into memory or onto local storage, reports real progress,
  honours cancellation, checks the size, and refuses a file that changed mid-copy.
- **`SaveVault`** is described in [saves.md](saves.md).
- **`SessionStore`** owns the session folders in Caches and the "keep recent games" store.
- **`GameScanner`** and **`Library`** turn a folder tree into a list of games and remember what was played.
- **`CRetroHost`** is the libretro host in plain C: loading a core with `dlopen`, the environment callback,
  options, states, discs, an audio queue with rate control, and the rewind buffer.

## Emulator cores

Each core is a separate signed framework inside the app (`Frameworks/<name>.framework`). Nothing links against
them; the host loads one with `dlopen` when a game starts and unloads it when the game ends. The app never
downloads code. See [cores.md](cores.md).

## A game's frame

The emulation thread waits for the display's refresh, reads the pads, runs one frame of the core, and presents.
A console whose frame rate is within 2% of the display's follows the display exactly, and the audio queue bends
its resampling by up to half a percent to match; that keeps the picture smooth without the sound running dry.
Other rates (50 Hz games) are paced with an accumulator.

- **Software cores** hand over pixels, which are converted to BGRA and uploaded to a Metal texture.
- **OpenGL ES cores** draw into a framebuffer whose colour buffer is an IOSurface; Metal reads the same surface as
  a texture, so the frame is never copied.
- **Filters** are one Metal fragment shader: sharp pixels, CRT, handheld LCD, smooth.

## No JIT

The host answers `RETRO_ENVIRONMENT_GET_JIT_CAPABLE` with false, and `CoreCatalog` forces each core's interpreter:
`mupen64plus-cpucore=cached_interpreter`, `swanstation_CPU_ExecutionMode=CachedInterpreter`,
`beetle_psx_hw_cpu_dynarec=disabled`, `pcsx_rearmed_drc=disabled`. A test checks those values stay put.

## Memory

Cartridge games sit in memory (the largest Nintendo 64 game is 64 MB). Disc games stay on storage. The rewind
buffer keeps differences between states and is capped at 64 MB.
