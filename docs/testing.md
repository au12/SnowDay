# Testing

What is tested, and where. A chat can't see the Apple TV, so this page is exact about the difference.

## Tested automatically (Linux, Swift 6.1)

`cd Packages/RetroKit && swift test` runs 54 tests. CI runs them before it builds anything.

| Area | Tests | Against |
|---|---|---|
| Saves | 20 | A local folder with injected faults: cut mid-write, cut between renames, full disk, read-only, offline, wiped device, conflicts both ways, a change during an upload |
| SMB | 10 | **A real Samba server** (`scripts/samba-test-server.sh`): listing, ranged reads, odd file names (accents, Japanese, emoji, long names), wrong password, read-only share, a 48 MB parallel copy, the server killed mid-copy and restarted, saves across an outage, a 2 MB disk filled for real |
| Shares and copying | 9 | Parallel chunks, cancel, failure cleanup, a file that changes mid-copy |
| Library | 10 | Scanning a mixed share, cue sheets, playlists, multi-disc sets, GameCube and PlayStation images told apart, checksums, search with typos, sessions and the 30-minute rule, kept games, the speed report, the BIOS check, zip files |
| Emulator host | 5 | **The real Mesen core** running a hand-written NES program from memory: picture, sound, battery RAM, save states, options. bsnes, SameBoy and mGBA load. Rewind and the audio queue by themselves |

## Tested in the tvOS simulator (CI, by hand)

`screens.yml` builds the app and Mesen (from source) for the simulator, launches it against a pretend share
(`scripts/make-demo-share.sh`: made-up names, filler files, and Snow Day's own NES test program), and pushes
pictures and logs to the `app-screens` branch.

What it has shown so far:

- The app starts, scans the folder and sorts 14 games into eight consoles.
- The home, console, search, settings and setup screens draw. Pictures are on `app-screens`.
- Mesen loads and runs the test program inside the app, the picture is drawn through Metal behind the pause menu,
  and the game's battery save lands in `Snow Day/saves/nes/…/battery.srm` on the share.
- **Over a real SMB server.** The run starts Homebrew's Samba on the Mac (`scripts/mac-samba.sh`) and points the
  app at it, so AMSMB2 runs on tvOS exactly as it would at home: the app signs in, scans 14 games, plays one, and
  its battery save, resume state, thumbnail, library index, log and speed report all land on the SMB share.
- Run-ahead runs (one frame, in the pause test) without trouble.
- Bugs it found, all fixed: the Metal shader didn't compile, so no game could draw; frames were paced by every
  wake-up instead of every screen refresh (117% speed); the home screen kept animating under a game; one
  unreadable folder stopped a whole scan; a password the Keychain refused was silently dropped.

What it can't show: speed, heat, memory limits, sound you can hear, real controllers, the Siri Remote, a real SMB
server, or anything about the A15. The simulator runs on a Mac with no real GPU.

## Tested only by compiling

The device build: CI builds it for Apple TV with Xcode 27.1 and all eight cores embedded. Building is not running.
The OpenGL ES bridge (Nintendo 64, PlayStation hardware rendering) has not run anywhere.

## Not tested at all yet

- Anything on a real Apple TV
- Nintendo 64 and PlayStation with real games and a real BIOS
- GameCube (the speed-test stand-in has not run anywhere)
- Speed, heat and memory: that is what the first build is for
- TestFlight delivery
- AMSMB2 on tvOS itself (the same library and version are tested on Linux)

## Running the Samba tests yourself

```sh
eval "$(sudo scripts/samba-test-server.sh start)"   # prints the SMB_TEST_* variables
cd Packages/RetroKit && swift test --filter SMBIntegrationTests
sudo scripts/samba-test-server.sh clean
```
