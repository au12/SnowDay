# Changelog

## v0.2.0 — 2026-12-19

Everything the speed test needs, plus box art, 7z, button remapping, run-ahead and cheats. The emulators are now
built from source, and the whole loop (scan, play, save) has run over a real SMB server in the tvOS simulator.
Still not run on a real Apple TV.

### Fixed
- **A folder the app can't read no longer stops the whole scan.** It is listed among the skipped files instead. Snow Day's own folder on the share (saves, BIOS files, art) is no longer scanned for games, so a BIOS file can't show up as a PlayStation disc.
- **When the Apple TV's Keychain won't keep the share's password,** Snow Day now says so in its log and remembers the password until it quits, instead of signing in with none.

### Added
- **Move any button.** Settings, Controllers: pick a console, choose one of its buttons and press the controller button you want for it. The button it replaces takes the old job, so nothing is ever unreachable. Each console keeps its own layout, with the console's own button names (Cross and Circle on PlayStation, Z on Nintendo 64), and the controller's own symbols.
- **GameCube emulator choice** in Settings, next to PlayStation and Nintendo 64.
- **Emulators built from source.** Every core in the app is now built from its source at the commit pinned in `Cores/cores.lock`, instead of taken from the libretro buildbot's nightly. Only the GameCube stand-in still comes from the buildbot.
- **Run-ahead** on the NES, Super NES, Game Boy, Game Boy Color and Game Boy Advance: one or two frames, set for all games in Settings or for one game in its pause menu. It runs the game ahead and shows that picture, so a press shows up sooner. Off by default; it costs two or three times the work per frame.
- **Cheats.** The pause menu has a Cheats page for any game whose emulator reads codes: type a Game Genie, Action Replay, GameShark or address:value code, name it, switch it on and off. Codes are kept with the game's saves on the share.
- **7z archives** for cartridge games, unpacked in memory with the LZMA SDK's public-domain decoder. Disc games in 7z are still refused, with a note to use .chd or .rvz.
- **Box art.** Found by the game's file name in libretro's thumbnail collection, kept on the Apple TV and copied to `Snow Day/art` on the share. Games without art keep a cover drawn from their name.

## v0.1.0 — 2026-12-18

The first build: the speed test. It finds your share, sorts your games by console, plays the cartridge consoles
and PlayStation, and writes a speed report to the share. It has run in the tvOS simulator, not yet on a real Apple TV.

### Added
- **Games from your share.** Find the server on your network or type its address, sign in, pick the folder. Games are sorted by console from their file names and folders.
- **Eight consoles in the library; six playable.** NES, Super NES, Game Boy, Game Boy Color, Game Boy Advance and PlayStation run through their emulators. Nintendo 64 is wired up through OpenGL ES but untested. GameCube is not in this build.
- **Saves that live on the share.** Battery saves, memory cards and save states are copied a few seconds after they change, and again on pause, Home and quit. Each copy goes up under a temporary name and is renamed into place, and the last five versions are kept.
- **Waiting saves.** If the server is away, saves queue on the Apple TV and the game shows "not backed up yet" until they arrive.
- **Home and quit.** Quit backs up, then deletes the game's local copy. Home saves a state at once and keeps the copy for half an hour. Every launch clears whatever was left behind.
- **The home screen.** Resume is one press from opening the app. Consoles sit in one row, each in its own colour, with a flicker of TV snow between them.
- **Pause menu.** Save and load states with thumbnails, fast-forward, rewind on the 2D consoles, four picture filters, per-game options, disc changes.
- **GameCube numbers for the speed test.** libretro's build of Dolphin stands in until the iCube engine is wired up, so the first report can say whether GameCube is worth it on this Apple TV.
- **Speed readout and report.** Speed, frame rate, the slowest 1% of frames, memory and heat, shown while playing and written to `Snow Day/reports/speed-report.txt` on the share.
