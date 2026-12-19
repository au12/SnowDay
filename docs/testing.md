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

## Tested only by compiling

The Apple TV app: the interface, Metal, sound, controllers, the OpenGL ES bridge. CI builds it for the simulator
and for the device once the build is green; see the latest run under Actions. Building is not running.

## Not tested at all yet

- Anything on a real Apple TV
- Nintendo 64 (needs the OpenGL ES bridge on a device) and PlayStation with real games and a real BIOS
- Speed, heat and memory: that is what the first build is for
- TestFlight delivery
- AMSMB2 on tvOS itself (the same library and version are tested on Linux)

## Running the Samba tests yourself

```sh
eval "$(sudo scripts/samba-test-server.sh start)"   # prints the SMB_TEST_* variables
cd Packages/RetroKit && swift test --filter SMBIntegrationTests
sudo scripts/samba-test-server.sh clean
```
