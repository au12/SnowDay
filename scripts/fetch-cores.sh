#!/bin/bash
# Fetches the tvOS emulator cores from the libretro buildbot and wraps each in a framework the app can embed.
# For the first speed test only: after that the cores are built from source at the commits in Cores/cores.lock
# (scripts/build-cores.sh). Runs on macOS; needs curl, unzip, install_name_tool and plutil.
#   scripts/fetch-cores.sh            all cores in Cores/cores.lock
#   scripts/fetch-cores.sh mgba_libretro mesen_libretro
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BASE="${LIBRETRO_BUILDBOT:-https://buildbot.libretro.com/nightly/apple/tvos-arm64/latest}"
OUT="$ROOT/Cores/build/appletvos"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$OUT"
wanted="$*"
trim() { printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'; }
joined=""
count=0
while IFS='|' read -r name repo commit build file; do
  case "$name" in \#*) continue ;; esac
  name="$(trim "$name")"; file="$(trim "$file")"; repo="$(trim "$repo")"
  [ -z "$name" ] && continue
  if [ -n "$wanted" ]; then
    keep=0; for w in $wanted; do if [ "$w" = "$name" ]; then keep=1; fi; done
    [ $keep -eq 1 ] || continue
  fi
  echo "Fetching $name"
  if ! curl -fsSL --retry 3 -o "$TMP/$name.zip" "$BASE/$file"; then echo "::warning::$name is not on the buildbot ($file)"; continue; fi
  rm -rf "$TMP/x"; mkdir "$TMP/x"; unzip -q "$TMP/$name.zip" -d "$TMP/x"
  dylib="$(find "$TMP/x" -name '*.dylib' | head -1)"
  [ -n "$dylib" ] || { echo "::warning::$name: no dylib in $file"; continue; }
  # Refuse anything that isn't an arm64 tvOS library.
  if ! xcrun vtool -show-build "$dylib" 2>/dev/null | grep -qiE "platform (TVOS|3)$|TVOS"; then
    echo "::warning::$name is not built for tvOS; skipped"; continue
  fi
  sum="$(shasum -a 256 "$dylib" | cut -d' ' -f1)"
  "$ROOT/scripts/make-framework.sh" "$dylib" "$name" "$OUT"
  entry="{\"name\":\"$name\",\"source\":\"$repo\",\"origin\":\"libretro buildbot nightly\",\"fetched\":\"$(date -u +%Y-%m-%d)\",\"sha256\":\"$sum\"}"
  if [ -n "$joined" ]; then joined="$joined,$entry"; else joined="$entry"; fi
  count=$((count + 1))
done < "$ROOT/Cores/cores.lock"
echo "{\"cores\":[${joined}]}" > "$ROOT/Cores/build/cores.json"
echo "Fetched $count cores into $OUT"
ls "$OUT"
