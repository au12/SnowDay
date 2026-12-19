#!/bin/bash
# Launches a simulator build of Snow Day against a pretend share, takes a picture of each screen, plays the
# test program for half a minute, and collects the pictures, the app's log and the speed report.
# This is as close as CI gets to an Apple TV. It proves the app starts, draws and runs a core; it says nothing
# about speed, sound you can hear, real controllers or a real server.
#   scripts/simulator-run.sh <SnowDay.app> <output folder>
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
app="$1"; out="$2"
ID=com.au12.snowday
mkdir -p "$out"; out="$(cd "$out" && pwd)"
# macOS has no timeout command. Nothing here may wait forever: a hung simulator would hide the whole log.
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
say() { echo "[$(date +%H:%M:%S)] $*"; }
demo="$(mktemp -d)/share"
"$ROOT/scripts/make-demo-share.sh" "$demo" > /dev/null

# Apple silicon runs nothing unsigned, the simulator included. Sign to run locally.
for fw in "$app"/Frameworks/*.framework; do [ -d "$fw" ] && codesign --force --sign - "$fw"; done
codesign --force --sign - "$app"

say "Looking for an Apple TV simulator"
udid="$(t 120 xcrun simctl list devices available | grep "Apple TV" | head -1 | grep -oE '[0-9A-F]{8}-[0-9A-F-]{27}')"
if [ -z "$udid" ]; then
  type="$(t 60 xcrun simctl list devicetypes | grep "Apple TV" | tail -1 | grep -oE 'com\.apple\.CoreSimulator\.SimDeviceType\.[A-Za-z0-9-]+')"
  say "None yet; making one ($type)"
  udid="$(t 120 xcrun simctl create "Snow Day TV" "$type")"
fi
say "Simulator: $(t 60 xcrun simctl list devices | grep "$udid")"
t 300 xcrun simctl boot "$udid" 2>&1 | tail -2
say "Waiting for it to start"
t 420 xcrun simctl bootstatus "$udid" -b > /dev/null 2>&1 || say "It didn't report ready in 7 minutes; carrying on"
say "Installing the app"
t 180 xcrun simctl install "$udid" "$app" || { echo "::error::The app wouldn't install in the simulator"; exit 1; }

picture() {
  t 60 xcrun simctl io "$udid" screenshot --type=png "$out/$1.png" > /dev/null 2>&1 || say "no picture for $1"
  sips -s format jpeg -s formatOptions 82 -Z 1920 "$out/$1.png" --out "$out/$1.jpg" > /dev/null 2>&1 && rm -f "$out/$1.png"
}
launch() {
  t 30 xcrun simctl terminate "$udid" $ID > /dev/null 2>&1
  sleep 1
  say "Launching for $1"
  t 60 xcrun simctl launch "$udid" $ID -SnowDayDemo "$demo" "${@:2}" 2>&1 | tail -1 || echo "::warning::launch failed for $1"
}
alive() { t 30 xcrun simctl spawn "$udid" launchctl list 2>/dev/null | grep -q "$ID" && echo yes || echo NO; }

launch 01-home;                              sleep 9;  picture 01-home;     echo "home: running $(alive)"
launch 02-console -SnowDayScreen console;    sleep 8;  picture 02-console;  echo "console: running $(alive)"
launch 03-search -SnowDayScreen search;      sleep 8;  picture 03-search;   echo "search: running $(alive)"
launch 04-settings -SnowDayScreen settings;  sleep 8;  picture 04-settings; echo "settings: running $(alive)"
launch 05-setup -SnowDayScreen setup;        sleep 8;  picture 05-setup;    echo "setup: running $(alive)"
launch 06-playing -SnowDayPlay "Snowball Fight.nes" -SnowDayQuitAfter 28
sleep 12; picture 06-playing; echo "playing: running $(alive)"
sleep 26; picture 07-after-quit; echo "after quit: running $(alive)"
launch 08-pause -SnowDayPlay "Sled Dog Derby.nes" -SnowDayScreen pause
sleep 12; picture 08-pause; echo "pause: running $(alive)"
t 30 xcrun simctl terminate "$udid" $ID > /dev/null 2>&1
# The simulator's own record of what the app printed.
t 90 xcrun simctl spawn "$udid" log show --last 6m --style compact --predicate 'process == "SnowDay"' 2>/dev/null | tail -400 > "$out/system-log.txt"

# What the app left on the pretend share: its log, the speed report, the saves.
if [ -d "$demo/Snow Day" ]; then
  (cd "$demo/Snow Day" && find . -type f | sort) > "$out/share-files.txt"
  cp "$demo/Snow Day/logs/snowday.log" "$out/snowday.log" 2>/dev/null
  cp "$demo/Snow Day/reports/speed-report.txt" "$out/speed-report.txt" 2>/dev/null
else
  echo "The app wrote nothing to the share." > "$out/share-files.txt"
fi
for f in "$HOME"/Library/Logs/DiagnosticReports/SnowDay*; do
  [ -f "$f" ] && head -c 20000 "$f" > "$out/crash-$(basename "$f").txt"
done
find "$out" -type f -size 0 -delete
echo "== collected"; ls -la "$out"
echo "== share files"; cat "$out/share-files.txt"
echo "== speed report"; cat "$out/speed-report.txt" 2>/dev/null || echo "(none)"
echo "== app log (last 60 lines)"; tail -60 "$out/snowday.log" 2>/dev/null || { echo "(none on the share; the simulator's record instead)"; grep -v "^$" "$out/system-log.txt" 2>/dev/null | tail -40; }
ls "$out"/crash-* > /dev/null 2>&1 && { echo "::warning::The app crashed in the simulator"; head -60 "$out"/crash-*; }
exit 0
