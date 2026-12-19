#!/bin/bash
# Makes a pretend share for screenshots and the simulator run: made-up game names, no real games.
# Every file is filler except the NES ones, which are Snow Day's own test program (scripts/make-test-rom.py).
#   scripts/make-demo-share.sh <folder>
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
out="$1"
rm -rf "$out"; mkdir -p "$out"
filler() { mkdir -p "$(dirname "$out/$1")"; head -c "$2" /dev/zero > "$out/$1"; }
rom() { mkdir -p "$(dirname "$out/$1")"; python3 "$ROOT/scripts/make-test-rom.py" "$out/$1"; }
rom "NES/Snowball Fight.nes"
rom "NES/Sled Dog Derby.nes"
rom "NES/Mitten Quest.nes"
filler "SNES/Icicle Kingdom.sfc" 524288
filler "SNES/Toboggan Run.sfc" 1048576
filler "Game Boy/Pocket Penguin.gb" 32768
filler "Game Boy Color/Hot Cocoa Tycoon.gbc" 65536
filler "GBA/Avalanche Alley.gba" 4194304
filler "GBA/Frost Tactics Advance.gba" 8388608
filler "PlayStation/Frostbite Rally (Disc 1).chd" 1048576
filler "PlayStation/Blizzard Blade.chd" 1048576
filler "N64/Glacier Golf 64.z64" 8388608
filler "N64/Ice Road Racers.z64" 8388608
filler "GameCube/Snowed In.rvz" 1048576
echo "Demo share at $out:"; (cd "$out" && find . -type f | sort)
