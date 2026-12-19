# Roadmap

Each phase is finished on a real Apple TV before the next is called done. The code for later phases may exist
earlier; "done" means seen working on hardware.

## Shipped

Nothing has been confirmed on hardware yet. v0.2.0 is the build to try.

## In progress

### Phase 0: the speed test (v0.1.0, v0.2.0)
- [x] App lists the share, copies a game and runs it
- [x] On-screen speed readout; report written to the share
- [x] PlayStation cores (SwanStation, Beetle PSX HW, PCSX ReARMed), software renderers
- [ ] Nintendo 64 with GLideN64: written, never run
- [ ] Nintendo 64 with ParaLLEl-RDP: needs the Vulkan path (MoltenVK). Not built
- [x] GameCube stand-in for the speed test (libretro's Dolphin build); never run
- [ ] GameCube through the iCube Dolphin build: waits for the speed report, which decides whether GameCube ships
- [ ] **Done when:** five minutes each of two N64, two PS1 and ten GameCube games, with the report on the share

### Phase 1: foundation
- [x] SMB client with parallel copy, deadlines and reconnecting (tested against Samba)
- [x] Session folders: delete on quit, keep for 30 minutes on Home, clear at launch (tested)
- [x] Saves: temporary name and rename, five versions, offline queue, conflicts, emergency store (tested)
- [x] Library scan and console detection (tested)
- [x] The four cartridge cores load in the host (tested on Linux)
- [x] Zip archives
- [x] 7z archives for cartridge games (the LZMA SDK's public-domain decoder; tested on Linux)
- [x] Cores built from source at the pinned commits (`scripts/build-cores.sh`, `cores.yml`): all eight build
- [ ] **Done when:** saves survive pulling the network cable, force-quitting and reinstalling, on the Apple TV

### Phase 2: interface
- [x] Home screen (concept C with the channel flicker), console screen, search, pause menu, one settings screen
- [x] Setup: find servers, sign in, pick share and folder, second location when the share is read-only
- [x] Controller remapping per console (remapping logic tested on Linux; the screen has only been compiled)
- [x] Box art by file name from libretro's thumbnail collection, kept on the Apple TV and copied to the share (tested on Linux)
- [ ] Box art matched by checksum or serial, for files that aren't No-Intro or Redump named
- [ ] **Done when:** Adam can set it up and resume a game without instructions

## Next

### Phase 3: PlayStation and Nintendo 64
Disc handling polish, best renderer from the report, per-game fixes, higher internal resolution.
**Done when:** the test games hold full speed for 30 minutes.

### Phase 4: GameCube
The Dolphin adapter, memory cards, per-game settings. Only if the speed test says so.
**Done when:** the games that passed Phase 0 hold full speed for 30 minutes.

### Phase 5: polish, in the order Adam chooses
- [x] Run-ahead on the 2D consoles (compiled and run in the simulator only)
- [x] Cheats, per game, kept on the share (host side tested with Mesen on Linux; the page has only been compiled)
Recent games in Top Shelf. RetroAchievements. Profiles for family members.
Starting disc games while they copy.

## Deferred

| Idea | Why | Revisit |
|---|---|---|
| Guest sign-in | libsmb2 can't do it on SMB 3.1.1 | When libsmb2 fixes guest tree connects, or if SMB moves to the backup client |
| GameCube through iCube's Dolphin | The speed report decides whether GameCube ships at all; the stand-in gives those numbers | When Adam's report is in |
| ParaLLEl-RDP (Vulkan through MoltenVK) | GLideN64 is measured first; ParaLLEl needs a whole Vulkan path | If GLideN64 falls short in the report |
| Recent games in Top Shelf | Needs an App Group, which means signing the archive with entitlements and a registered Apple TV | After TestFlight works and the Apple TV is registered |
| RetroAchievements, profiles, starting discs while they copy | Phase 5, in the order Adam picks. Discs copy in seconds over Ethernet, so play-while-copying matters least | After the first build has been tried on the Apple TV |
| 7z disc images | Would need the whole disc in memory to unpack | Not planned: .chd and .rvz are better |
