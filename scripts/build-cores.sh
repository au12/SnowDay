#!/bin/bash
# Builds emulator cores from source at the commits pinned in Cores/cores.lock and wraps each in a framework.
# This is how release builds are meant to get their cores; scripts/fetch-cores.sh (the libretro buildbot) is
# only for the first speed test. Runs on macOS with Xcode. Cores whose build is "cmake" are not handled yet.
#   scripts/build-cores.sh                      every make-based core, for Apple TV
#   scripts/build-cores.sh mesen_libretro       just these
#   scripts/build-cores.sh --simulator mesen_libretro    for the tvOS simulator (used by the CI smoke test)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK=appletvos
if [ "${1:-}" = "--simulator" ]; then SDK=appletvsimulator; shift; fi
wanted="$*"
OUT="$ROOT/Cores/build/$SDK"
WORK="${CORES_WORK:-$ROOT/Cores/build/src}"
mkdir -p "$OUT" "$WORK"
SDKPATH="$(xcrun --sdk "$SDK" --show-sdk-path)"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
trim() { printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'; }
built=""; failed=""; joined=""
while IFS='|' read -r name repo commit build file; do
  case "$name" in \#*) continue ;; esac
  name="$(trim "$name")"; repo="$(trim "$repo")"; commit="$(trim "$commit")"; build="$(trim "$build")"
  [ -z "$name" ] && continue
  if [ -n "$wanted" ]; then
    keep=0; for w in $wanted; do if [ "$w" = "$name" ]; then keep=1; fi; done
    [ $keep -eq 1 ] || continue
  fi
  case "$build" in
    make:*) ;;
    *) echo "::warning::$name: build system '$build' isn't handled by this script yet"; failed="$failed $name"; continue ;;
  esac
  spec="${build#make:}"
  dir="${spec%% *}"
  extra=""; if [ "$spec" != "$dir" ]; then extra="${spec#* }"; fi
  src="$WORK/$name"
  echo "== $name at $commit"
  if [ ! -d "$src/.git" ]; then
    rm -rf "$src"; mkdir -p "$src"
    git -C "$src" init -q && git -C "$src" remote add origin "$repo"
  fi
  if ! git -C "$src" fetch -q --depth 1 origin "$commit" || ! git -C "$src" checkout -q -f FETCH_HEAD; then
    echo "::warning::$name: couldn't fetch $commit"; failed="$failed $name"; continue
  fi
  git -C "$src" submodule update -q --init --recursive --depth 1 2>/dev/null || true
  # libretro makefiles take the SDK and the minimum-version flag as variables; on the command line they win.
  if [ "$SDK" = "appletvsimulator" ]; then
    minflag="-target arm64-apple-tvos17.0-simulator"
  else
    minflag="-mappletvos-version-min=17.0"
  fi
  log="$WORK/$name.log"
  # shellcheck disable=SC2086
  if ! make -C "$src/$dir" $extra platform=tvos-arm64 IOSSDK="$SDKPATH" MINVERSION="$minflag" -j"$JOBS" > "$log" 2>&1; then
    echo "::warning::$name didn't build. Last lines:"; grep -E "error|Error" "$log" | tail -15; tail -5 "$log"
    failed="$failed $name"; continue
  fi
  dylib="$(find "$src" -name '*_libretro*.dylib' -newer "$log" 2>/dev/null | head -1)"
  [ -n "$dylib" ] || dylib="$(find "$src" -name '*_libretro*.dylib' | head -1)"
  if [ -z "$dylib" ]; then echo "::warning::$name built but left no dylib"; failed="$failed $name"; continue; fi
  xcrun vtool -show-build "$dylib" | grep -iE "platform|minos" | head -2
  "$ROOT/scripts/make-framework.sh" "$dylib" "$name" "$OUT"
  sum="$(shasum -a 256 "$dylib" | cut -d' ' -f1)"
  entry="{\"name\":\"$name\",\"source\":\"$repo\",\"origin\":\"built from source at $commit\",\"fetched\":\"$(date -u +%Y-%m-%d)\",\"sha256\":\"$sum\"}"
  if [ -n "$joined" ]; then joined="$joined,$entry"; else joined="$entry"; fi
  built="$built $name"
done < "$ROOT/Cores/cores.lock"
if [ "$SDK" = "appletvos" ] || [ ! -f "$ROOT/Cores/build/cores.json" ]; then echo "{\"cores\":[${joined}]}" > "$ROOT/Cores/build/cores.json"; fi
echo "Built:${built:- none}"
echo "Not built:${failed:- none}"
[ -n "$built" ]
