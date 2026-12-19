#!/bin/bash
# Xcode build phase: copies the core frameworks built for this platform into the app and signs them.
# Cores live in Cores/build/<platform>/ (see scripts/fetch-cores.sh). A build with no cores still works:
# the app then says which emulator is missing instead of crashing.
set -euo pipefail
SRC="$SRCROOT/Cores/build/$PLATFORM_NAME"
DEST="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
MANIFEST="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/cores.json"
mkdir -p "$DEST"
if [ -f "$SRCROOT/Cores/build/cores.json" ]; then cp "$SRCROOT/Cores/build/cores.json" "$MANIFEST"; else echo '{"cores":[]}' > "$MANIFEST"; fi
if [ ! -d "$SRC" ]; then
  echo "warning: no emulator cores for $PLATFORM_NAME in Cores/build (run scripts/fetch-cores.sh)"
  exit 0
fi
count=0
for fw in "$SRC"/*.framework; do
  [ -d "$fw" ] || continue
  name="$(basename "$fw")"
  rm -rf "$DEST/$name"
  cp -R "$fw" "$DEST/$name"
  if [ "${CODE_SIGNING_ALLOWED:-NO}" = "YES" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
    codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --timestamp=none --generate-entitlement-der "$DEST/$name"
  fi
  count=$((count + 1))
done
echo "Embedded $count emulator cores for $PLATFORM_NAME"
