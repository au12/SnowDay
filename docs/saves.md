# Saves

tvOS may delete everything an app stores on the Apple TV, apart from about 500 KB of preferences. So the share
holds the real copy of every save, and the Apple TV only ever holds a working copy.

## What is kept, and where

Everything lives under one folder named `Snow Day`, in the games folder or in the second place you chose when the
games share is read-only.

| Folder | Contents |
|---|---|
| `saves/<console>/<game>/battery.srm` | Battery save |
| `saves/<console>/<game>/files/` | Memory cards and other files the emulator writes |
| `saves/<console>/<game>/slot1.state` … `slot4.state`, `auto.state` | Save states, each with a `.png` thumbnail |
| `saves/<console>/<game>/.history/` | Older versions |
| `library/index.json` | The game list, favorites and play times |
| `bios/` | BIOS files you supply |
| `reports/`, `logs/` | The speed report and the app's log |

## When a save is copied

A few seconds after it changes, and again on pause, on Home and on quit. Quit waits for the backup before it
deletes the game's local copy.

## How a copy is made safe

1. The new save is written under a temporary name that carries its size and checksum.
2. It is read back and compared.
3. The current save moves into `.history/`.
4. The new one is renamed into place.

A connection that drops at any step leaves a whole save behind. If it drops between steps 3 and 4, the next
launch finds the finished temporary file, checks it against the checksum in its name, and completes the rename.
The live copy plus four older ones are kept: five versions.

## When the server is away

Saves queue on the Apple TV and the game shows **not backed up yet** until they arrive. The queue is retried by
itself. Small saves that are still waiting when the app closes are also written into the preferences tvOS won't
delete (up to about 300 KB), so a wipe while the server is down doesn't take a battery save with it.

If the server is away when a game starts, Snow Day uses the last copy this Apple TV saw. If it has none, it won't
start the game with an empty save: it says the server is away and asks you to try again.

## When two copies disagree

The newer one becomes the save. The other is kept in `.history/`, marked `.conflict` if it was the Apple TV's.

## Tested

Each of these is a test that runs in CI: a connection cut mid-write, a connection cut between the two renames, a
full disk, a read-only share, the server stopped and restarted (against a real Samba server), a wiped Apple TV,
both directions of a conflict, and a change made while an upload was in flight. See [testing.md](testing.md).
None of it has yet been tried on a real Apple TV with a real cable pulled.
