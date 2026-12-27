#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"
APP_DIR="$HOME/Applications/BlackHole Switch.app"

mkdir -p "$BIN_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"

echo "1/3 Kompiluji CLI nástroj -> $BIN_DIR/bh ..."
swiftc -O \
  "$ROOT_DIR/Sources/AudioCore/AudioCore.swift" \
  "$ROOT_DIR/Sources/BHCLI/CLI.swift" \
  -framework CoreAudio \
  -framework AudioToolbox \
  -framework AppKit \
  -o "$BIN_DIR/bh"

echo "2/3 Kompiluji Menu Bar aplikaci -> $APP_DIR ..."
swiftc -O \
  "$ROOT_DIR/Sources/AudioCore/AudioCore.swift" \
  "$ROOT_DIR/Sources/BlackHoleSwitchApp/MenuBarApp.swift" \
  -framework CoreAudio \
  -framework AudioToolbox \
  -framework AppKit \
  -framework SwiftUI \
  -o "$APP_DIR/Contents/MacOS/BlackHoleSwitch"

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>BlackHoleSwitch</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.bh.BlackHoleSwitch</string>
    <key>CFBundleName</key>
    <string>BlackHole Switch</string>
    <key>CFBundleDisplayName</key>
    <string>BlackHole Switch</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$BIN_DIR/bh" >/dev/null 2>&1 || true
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

# Pokud Menu Bar aplikace běží, restartujeme ji na novou verzi
if launchctl print "gui/$(id -u)/com.local.bh.menubar" >/dev/null 2>&1; then
    launchctl kickstart -k "gui/$(id -u)/com.local.bh.menubar"
elif pgrep -x BlackHoleSwitch >/dev/null 2>&1; then
    pkill -x BlackHoleSwitch || true
    sleep 0.3
    open "$APP_DIR"
fi

echo "3/3 Hotovo!"
