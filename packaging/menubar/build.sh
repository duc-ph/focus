#!/usr/bin/env bash
#
# Build the Focus menu-bar app from Focus.swift, ad-hoc sign it, and install it.
#
# Usage:
#   ./build.sh [--login] [DEST_DIR]
#     --login    also start Focus automatically at login (LaunchAgent)
#     DEST_DIR   where to install Focus.app (default: ~/Applications)
#
set -euo pipefail

VERSION="1.1.0"
BUNDLE_ID="com.ducpham.focus.menubar"
HERE="$(cd "$(dirname "$0")" && pwd)"

LOGIN=0
if [[ "${1:-}" == "--login" ]]; then LOGIN=1; shift; fi
DEST="${1:-$HOME/Applications}"
APP="$DEST/Focus.app"

BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

echo "Compiling Focus.swift..."
swiftc -O -framework Cocoa -o "$BUILD/Focus" "$HERE/Focus.swift"

echo "Assembling ${APP}..."
mkdir -p "$DEST"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
mv "$BUILD/Focus" "$APP/Contents/MacOS/Focus"
printf 'APPL????' > "$APP/Contents/PkgInfo"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Focus</string>
    <key>CFBundleDisplayName</key><string>Focus</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleExecutable</key><string>Focus</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>Focus opens Terminal to run focus commands that need your confirmation or password.</string>
</dict>
</plist>
PLIST

echo "Ad-hoc signing..."
codesign --force --sign - "$APP"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

if [[ "$LOGIN" == "1" ]]; then
  AGENT="$HOME/Library/LaunchAgents/${BUNDLE_ID}.plist"
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>${BUNDLE_ID}</string>
    <key>ProgramArguments</key>
    <array><string>${APP}/Contents/MacOS/Focus</string></array>
    <key>RunAtLoad</key><true/>
</dict>
</plist>
PLIST
  # Stop any running copy first so RunAtLoad doesn't add a second menu-bar icon.
  pkill -f "${APP}/Contents/MacOS/Focus" 2>/dev/null || true
  # Modern launchctl (bootstrap/bootout); fall back to load/unload on older macOS.
  launchctl bootout "gui/$UID/${BUNDLE_ID}" 2>/dev/null || true
  if ! launchctl bootstrap "gui/$UID" "$AGENT" 2>/dev/null; then
    launchctl unload "$AGENT" 2>/dev/null || true
    launchctl load "$AGENT"
  fi
  echo "  Login agent installed -> $AGENT"
  echo "  (RunAtLoad started it; it will also start at every login.)"
else
  # No agent: launch it now so the menu-bar icon appears immediately.
  open "$APP"
fi

echo
echo "Installed ${APP}"
echo "  A lock icon should now be in your menu bar."
[[ "$LOGIN" == "1" ]] || echo "  Start at login:  ./build.sh --login"
