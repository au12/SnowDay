#!/bin/bash
# Builds emulator cores from source at the commits pinned in Cores/cores.lock and wraps each in a framework.
# This is how release builds are meant to get their cores; scripts/fetch-cores.sh (the libretro buildbot) is
# only for the first speed test. Runs on macOS with Xcode (and CMake for the cores that use it).
# A core can have a prepare step, Cores/patches/<name>.sh, run in its source folder before the build: small fixes
# for the current SDK, or a tool the build expects to have run first.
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
# Makefiles that don't pass a minimum-version flag would otherwise get the SDK's own version (27.0), and the core
# would refuse to load on older tvOS. clang reads this when no flag is given.
export TVOS_DEPLOYMENT_TARGET=17.0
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
    make:*|cmake|cmake:*) ;;
    *) echo "::warning::$name: build system '$build' isn't handled by this script yet"; failed="$failed $name"; continue ;;
  esac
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
  log="$WORK/$name.log"
  : > "$log"
  if [ -f "$ROOT/Cores/patches/$name.sh" ]; then
    echo "  prepare step: Cores/patches/$name.sh"
    # The prepare step may build tools for this Mac, so it doesn't get the tvOS deployment target.
    if ! (cd "$src" && env -u TVOS_DEPLOYMENT_TARGET bash "$ROOT/Cores/patches/$name.sh") >> "$log" 2>&1; then
      echo "::warning::$name: the prepare step failed"; tail -20 "$log"; failed="$failed $name"; continue
    fi
  fi
  ok=1
  case "$build" in
    make:*)
      spec="${build#make:}"
      dir="${spec%% *}"
      extra=""; if [ "$spec" != "$dir" ]; then extra="${spec#* }"; fi
      # libretro makefiles take the SDK and the minimum-version flag as variables; on the command line they win.
      # Some call the SDK IOSSDK, some TVOSSDK.
      if [ "$SDK" = "appletvsimulator" ]; then minflag="-target arm64-apple-tvos17.0-simulator"; else minflag="-mappletvos-version-min=17.0"; fi
      # shellcheck disable=SC2086
      make -C "$src/$dir" $extra platform=tvos-arm64 IOSSDK="$SDKPATH" TVOSSDK="$SDKPATH" MINVERSION="$minflag" -j"$JOBS" >> "$log" 2>&1 || ok=0
      ;;
    cmake*)
      opts="${build#cmake}"; opts="${opts#:}"
      bdir="$src/build-$SDK"
      # shellcheck disable=SC2086
      cmake -S "$src" -B "$bdir" -DCMAKE_BUILD_TYPE=Release -DCMAKE_SYSTEM_NAME=tvOS -DCMAKE_OSX_SYSROOT="$SDK" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO \
        $opts >> "$log" 2>&1 && cmake --build "$bdir" --target "$name" -j"$JOBS" >> "$log" 2>&1 || ok=0
      ;;
  esac
  if [ $ok -eq 0 ]; then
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
