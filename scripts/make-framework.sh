#!/bin/bash
# Wraps one dylib in a .framework: the only form of loadable code tvOS and TestFlight accept inside an app.
#   make-framework.sh <dylib> <name> <output folder>
set -euo pipefail
dylib="$1"; name="$2"; out="$3"
platform=AppleTVOS; case "$out" in *appletvsimulator*) platform=AppleTVSimulator ;; esac
fw="$out/$name.framework"
rm -rf "$fw"; mkdir -p "$fw"
cp "$dylib" "$fw/$name"
install_name_tool -id "@rpath/$name.framework/$name" "$fw/$name" 2>/dev/null
bundle="com.au12.snowday.core.$(echo "$name" | tr '_' '-')"
cat > "$fw/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>$name</string>
  <key>CFBundleIdentifier</key><string>$bundle</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>$platform</string></array>
  <key>MinimumOSVersion</key><string>17.0</string>
  <key>UIDeviceFamily</key><array><integer>3</integer></array>
</dict></plist>
PLIST
plutil -convert binary1 "$fw/Info.plist" 2>/dev/null || true
echo "  $name.framework ($(du -h "$fw/$name" | cut -f1))"
