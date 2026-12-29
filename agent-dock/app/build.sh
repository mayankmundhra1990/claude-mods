#!/bin/bash
# Build "Agent Dock.app" into ../build/ with only the Command Line Tools (no Xcode).
#   ./build.sh          release build + app bundle + ad-hoc signature
#   ./build.sh test     run the unit tests (swift-testing)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$(cd "$HERE/.." && pwd)/build"
cd "$HERE"

# The installed CLT ships a stale PackageDescription *.private.swiftinterface (Feb 2024) next to a
# newer libPackageDescription.dylib, so every Package.swift fails to link ("Undefined symbols ...
# Package.__allocating_init"). Point SwiftPM at a cleaned copy of ManifestAPI instead of touching /Library.
CLT_API=/Library/Developer/CommandLineTools/usr/lib/swift/pm/ManifestAPI
if ls "$CLT_API"/PackageDescription.swiftmodule/*.private.swiftinterface >/dev/null 2>&1; then
  PMLIBS="$OUT/.pmlibs"
  if [ ! -f "$PMLIBS/ManifestAPI/libPackageDescription.dylib" ] || [ "$CLT_API/libPackageDescription.dylib" -nt "$PMLIBS/ManifestAPI/libPackageDescription.dylib" ]; then
    rm -rf "$PMLIBS"; mkdir -p "$PMLIBS"
    cp -R "$CLT_API" "$PMLIBS/"
    rm -f "$PMLIBS"/ManifestAPI/PackageDescription.swiftmodule/*.private.swiftinterface
  fi
  export SWIFTPM_CUSTOM_LIBS_DIR="$PMLIBS"
fi

# Second CLT problem: a stale usr/include/swift/module.modulemap (Aug 2023) redefines module
# SwiftBridging next to the current bridging.modulemap, so Foundation fails to build ("this SDK is
# not supported by the compiler"). Hide the stale file from the compiler with a VFS overlay.
FLAGS=()
STALE=/Library/Developer/CommandLineTools/usr/include/swift/module.modulemap
if [ -f "$STALE" ] && [ -f "${STALE%/*}/bridging.modulemap" ] && grep -q SwiftBridging "$STALE"; then
  mkdir -p "$OUT/.vfs"
  : > "$OUT/.vfs/empty.modulemap"
  cat > "$OUT/.vfs/overlay.yaml" <<YAML
{ "version": 0, "case-sensitive": "false", "roots": [ { "type": "directory", "name": "${STALE%/*}",
  "contents": [ { "type": "file", "name": "module.modulemap", "external-contents": "$OUT/.vfs/empty.modulemap" } ] } ] }
YAML
  FLAGS=(-Xswiftc -vfsoverlay -Xswiftc "$OUT/.vfs/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$OUT/.vfs/overlay.yaml")
fi

if [ "${1:-}" = "test" ]; then
  exec swift test "${FLAGS[@]}"
fi

swift build -c release --product AgentDock "${FLAGS[@]}"
BIN="$(swift build -c release --show-bin-path "${FLAGS[@]}")/AgentDock"

APP="$OUT/Agent Dock.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AgentDock"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Agent Dock</string>
  <key>CFBundleDisplayName</key><string>Agent Dock</string>
  <key>CFBundleIdentifier</key><string>ai.agentropic.agentdock</string>
  <key>CFBundleExecutable</key><string>AgentDock</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Agent Dock brings the iTerm window of the Claude session you click to the front.</string>
</dict>
</plist>
PLIST
codesign --force -s - "$APP"
codesign --verify "$APP" && echo "built: $APP"
