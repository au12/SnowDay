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
# The command runs in its own process group and the whole group is killed at the limit, so a child that
# outlives its parent can't keep a pipe open.
t() {
  perl -e 'my $s = shift; my $p = fork; if (!$p) { setpgrp(0, 0); exec @ARGV; exit 127 }
           $SIG{ALRM} = sub { kill "KILL", -$p; exit 124 }; alarm $s; waitpid($p, 0); exit($? >> 8)' "$@"
}
say() { echo "[$(date +%H:%M:%S)] $*"; }
demo="$(mktemp -d)/share"
"$ROOT/scripts/make-demo-share.sh" "$demo" > /dev/null

# Apple silicon runs nothing unsigned, the simulator included. Sign to run locally.
for fw in "$app"/Frameworks/*.framework; do [ -d "$fw" ] && codesign --force --sign - "$fw"; done
codesign --force --sign - "$app"

say "Looking for an Apple TV simulator"
# The 1080p Apple TV: a 4K simulator draws four times the pixels in software on a runner with no real GPU.
t 120 xcrun simctl list devices available > "$out/devices.txt" 2>&1
udid="$(grep "Apple TV" "$out/devices.txt" | grep "1080p" | head -1 | grep -oE '[0-9A-F]{8}-[0-9A-F-]{27}')"
[ -n "$udid" ] || udid="$(grep "Apple TV" "$out/devices.txt" | grep -v "4K" | head -1 | grep -oE '[0-9A-F]{8}-[0-9A-F-]{27}')"
rm -f "$out/devices.txt"
if [ -z "$udid" ]; then
  t 60 xcrun simctl list devicetypes > "$out/types.txt" 2>&1
  type="$(grep "Apple TV" "$out/types.txt" | grep "1080p" | tail -1 | grep -oE 'com\.apple\.CoreSimulator\.SimDeviceType\.[A-Za-z0-9-]+')"
  [ -n "$type" ] || type="$(grep "Apple TV" "$out/types.txt" | tail -1 | grep -oE 'com\.apple\.CoreSimulator\.SimDeviceType\.[A-Za-z0-9-]+')"
  rm -f "$out/types.txt"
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
# A simulator app is a process on this Mac, so the surest way to end it is to kill it here.
stop_app() { pkill -9 -f "/SnowDay.app/SnowDay" 2>/dev/null; sleep 2; }
launch() {
  stop_app
  say "Launching for $1"
  t 60 xcrun simctl launch "$udid" $ID -SnowDayDemo "$demo" "${@:2}" > "$out/launch.txt" 2>&1 || echo "::warning::launch failed for $1"
  cat "$out/launch.txt"; rm -f "$out/launch.txt"
}
alive() { t 30 xcrun simctl spawn "$udid" launchctl list > "$out/alive.txt" 2>/dev/null; grep -q "$ID" "$out/alive.txt" && echo yes || echo NO; rm -f "$out/alive.txt"; }

if [ "${ONLY_SMB:-0}" != "1" ]; then
launch 01-home;                              sleep 9;  picture 01-home;     echo "home: running $(alive)"
launch 02-console -SnowDayScreen console;    sleep 8;  picture 02-console;  echo "console: running $(alive)"
launch 03-search -SnowDayScreen search;      sleep 8;  picture 03-search;   echo "search: running $(alive)"
launch 04-settings -SnowDayScreen settings;  sleep 8;  picture 04-settings; echo "settings: running $(alive)"
launch 04b-controllers -SnowDayScreen controllers; sleep 8; picture 04b-controllers; echo "controllers: running $(alive)"
launch 05-setup -SnowDayScreen setup;        sleep 8;  picture 05-setup;    echo "setup: running $(alive)"
launch 06-playing -SnowDayPlay "Snowball Fight.nes" -SnowDayQuitAfter 40
sleep 15; picture 06-playing; say "playing: running $(alive)"
sleep 40; picture 07-after-quit; say "after quit: running $(alive)"
launch 08-pause -SnowDayPlay "Sled Dog Derby.nes" -SnowDayScreen pause -SnowDayRunAhead 1
sleep 12; picture 08-pause; say "pause: running $(alive)"
fi

# The same game again, this time from a real SMB server on this Mac, if one was started (scripts/mac-samba.sh).
if [ "${WITH_SMB:-1}" = "1" ]; then
  smbshare="/tmp/snowday-smb-share"
  "$ROOT/scripts/make-demo-share.sh" "$smbshare" > /dev/null
  chmod -R a+rwX "$smbshare"
  "$ROOT/scripts/mac-samba.sh" start "$smbshare" > "$out/smb-env.txt" 2> "$out/smb-start.txt" && . "$out/smb-env.txt"
  if grep -q SNOWDAY_SMB= "$out/smb-env.txt" 2> /dev/null; then
    say "SMB server up: $SNOWDAY_SMB"
    smbargs=(-SnowDaySMB "$SNOWDAY_SMB" -SnowDayUser "$SNOWDAY_SMB_USER" -SnowDayPassword "$SNOWDAY_SMB_PASSWORD")
    launch 09-smb-home "${smbargs[@]}"; sleep 15; picture 09-smb-home; say "smb home: running $(alive)"
    launch 10-smb-playing "${smbargs[@]}" -SnowDayPlay "Mitten Quest.nes" -SnowDayQuitAfter 30
    sleep 15; picture 10-smb-playing; sleep 30; picture 11-smb-after-quit; say "smb after quit: running $(alive)"
    (cd "$smbshare" && find "Snow Day" -type f 2> /dev/null | sort) > "$out/smb-share-files.txt"
    sudo sh -c 'tail -n 120 /tmp/snowday-mac-samba/log/*' > "$out/smb-server-log.txt" 2>&1
    "$ROOT/scripts/mac-samba.sh" stop
  else
    say "No SMB server; skipping that part"
  fi
fi

stop_app
# The simulator's own record of what the app printed.
say "Collecting the simulator's log"
t 120 xcrun simctl spawn "$udid" log show --last 9m --style compact --predicate 'process == "SnowDay" AND senderImagePath ENDSWITH "Foundation"' > "$out/system-log-full.txt" 2>/dev/null
tail -300 "$out/system-log-full.txt" | cut -c1-600 > "$out/system-log.txt"; rm -f "$out/system-log-full.txt"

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
echo "== SMB share files"; cat "$out/smb-share-files.txt" 2>/dev/null || echo "(nothing written over SMB)"
echo "== SMB server log"; grep -iE "error|denied|fail|NT_STATUS|auth" "$out/smb-server-log.txt" 2>/dev/null | head -40
echo "== speed report"; cat "$out/speed-report.txt" 2>/dev/null || echo "(none)"
echo "== app log (last 60 lines)"; tail -60 "$out/snowday.log" 2>/dev/null || { echo "(none on the share; the simulator's record instead)"; grep -v "^$" "$out/system-log.txt" 2>/dev/null | tail -40; }
ls "$out"/crash-* > /dev/null 2>&1 && { echo "::warning::The app crashed in the simulator"; head -60 "$out"/crash-*; }
exit 0
