#!/bin/bash
# Writes Cores/build/cores.json from the frameworks in Cores/build/appletvos: each core's source, how it was made
# and the SHA-256 of its binary. The app shows this under About.
#   scripts/core-manifest.sh "names fetched from the buildbot"
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fetched=" ${1:-} "
trim() { printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'; }
joined=""
while IFS='|' read -r name repo commit build file; do
  case "$name" in \#*) continue ;; esac
  name="$(trim "$name")"; repo="$(trim "$repo")"; commit="$(trim "$commit")"
  [ -z "$name" ] && continue
  bin="$ROOT/Cores/build/appletvos/$name.framework/$name"
  [ -f "$bin" ] || continue
  case "$fetched" in *" $name "*) origin="libretro buildbot nightly" ;; *) origin="built from source at $commit" ;; esac
  sum="$(shasum -a 256 "$bin" | cut -d' ' -f1)"
  entry="{\"name\":\"$name\",\"source\":\"$repo\",\"origin\":\"$origin\",\"fetched\":\"$(date -u +%Y-%m-%d)\",\"sha256\":\"$sum\"}"
  if [ -n "$joined" ]; then joined="$joined,$entry"; else joined="$entry"; fi
done < "$ROOT/Cores/cores.lock"
echo "{\"cores\":[${joined}]}" > "$ROOT/Cores/build/cores.json"
echo "Manifest: $(grep -o '"name"' "$ROOT/Cores/build/cores.json" | wc -l | tr -d ' ') cores"
