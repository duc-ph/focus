#!/usr/bin/env bash
#
# Build Focus.app and pack it into dist/Focus-<version>.dmg.
#
# This only builds. It installs nothing and changes nothing on this Mac
# outside the repo's .build/ and dist/ folders.
#
# Usage:
#   scripts/build-dmg.sh
#
# Optional, for people with a paid Apple Developer account:
#   CODESIGN_IDENTITY="Developer ID Application: …"   sign for distribution
#   NOTARIZE_PROFILE=<notarytool keychain profile>     also notarize + staple
# Without them the app is ad-hoc signed, and each person approves it once in
# System Settings → Privacy & Security → Open Anyway (see README.md).
#
# Optional icon: put a 1024×1024 PNG at app/AppIcon.png.
#
# The window that opens from the disk image is arranged with Finder (the app on
# the left, Applications on the right, an arrow between them), so a Finder
# window flashes up briefly while this runs.
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUNDLE_ID="com.ducpham.focus.menubar"
ICON_PNG="$ROOT/app/AppIcon.png"

# ---- build -------------------------------------------------------------------
# Universal (Apple silicon + Intel) when the toolchain can do it (needs full
# Xcode); otherwise for this Mac's own processor only.
UNIVERSAL=(--arch arm64 --arch x86_64)
if swift build -c release "${UNIVERSAL[@]}"; then
  BIN="$(swift build -c release "${UNIVERSAL[@]}" --show-bin-path)"
else
  echo "Universal build not available; building for this Mac's processor only."
  swift build -c release
  BIN="$(swift build -c release --show-bin-path)"
fi

# The version lives in one place (Sources/FocusCore/Version.swift); ask the
# freshly built helper for it instead of repeating it here.
VERSION="$("$BIN/focus-helper" --version | awk '{print $2}')"
[[ -n "$VERSION" ]] || { echo "could not read the version from focus-helper" >&2; exit 1; }
echo "Packaging Focus $VERSION ($(lipo -archs "$BIN/Focus"))"

# ---- assemble Focus.app ------------------------------------------------------
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/dmg/Focus.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/Focus" "$APP/Contents/MacOS/Focus"
cp "$BIN/focus-helper" "$APP/Contents/MacOS/focus-helper"
printf 'APPL????' > "$APP/Contents/PkgInfo"

ICON_KEY=""
if [[ -f "$ICON_PNG" ]]; then
  ICONSET="$STAGE/AppIcon.iconset"
  mkdir "$ICONSET"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICON_PNG" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" "$ICON_PNG" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  mkdir "$APP/Contents/Resources"
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  ICON_KEY="<key>CFBundleIconFile</key><string>AppIcon</string>"
fi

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
    <key>NSHighResolutionCapable</key><true/>
    ${ICON_KEY}
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# ---- sign: the helper first, then the app around it ----------------------------
IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -n "$IDENTITY" ]]; then
  echo "Signing with Developer ID + hardened runtime ($IDENTITY)..."
  SIGN=(codesign --force --options runtime --timestamp --sign "$IDENTITY")
else
  # Hardened runtime even without a Developer ID: macOS then ignores DYLD_*
  # library injection for the helper (which runs as root) and for the app.
  echo "Ad-hoc signing with hardened runtime (no Apple Developer account needed)..."
  SIGN=(codesign --force --options runtime --sign -)
fi
"${SIGN[@]}" --identifier "com.ducpham.focus.helper" "$APP/Contents/MacOS/focus-helper"
"${SIGN[@]}" "$APP"
codesign --verify --deep --strict "$APP"
codesign --verify --strict "$APP/Contents/MacOS/focus-helper"
for signed in "$APP" "$APP/Contents/MacOS/focus-helper"; do
  details="$(codesign --display --verbose "$signed" 2>&1)"
  [[ "$details" == *flags=*runtime* ]] \
    || { echo "hardened runtime is missing from $signed" >&2; exit 1; }
done

# ---- disk image: the app, a shortcut to Applications, and a picture that says
# ---- "drag one onto the other" -------------------------------------------------
ln -s /Applications "$STAGE/dmg/Applications"
mkdir "$STAGE/dmg/.background"
swift "$ROOT/scripts/dmg-background.swift" "$STAGE/dmg/.background/background.png"

mkdir -p "$ROOT/dist"
DMG="$ROOT/dist/Focus-$VERSION.dmg"

# An earlier build that is still open in Finder would be a second disk called
# "Focus" and the layout step below could not tell them apart. Close those.
while read -r mounted; do
  [[ -n "$mounted" ]] && hdiutil detach "$mounted" >/dev/null 2>&1 || true
done < <(hdiutil info | awk -v image="$DMG" '
  $1 == "image-path" { ours = ($0 ~ image "$") }
  ours && /\/Volumes\// { sub(/.*\/Volumes\//, "/Volumes/"); print }')
rm -f "$DMG"

# Finder only remembers a window layout on a disk it can write to, so: make a
# writable image, let Finder arrange it, then compress it into the final one.
DRAFT="$STAGE/draft.dmg"
hdiutil create -volname "Focus" -srcfolder "$STAGE/dmg" -fs HFS+ -format UDRW -ov "$DRAFT" >/dev/null
if [[ -e /Volumes/Focus ]]; then
  echo "NOTE: a disk called Focus is already open, so the window layout is skipped." >&2
  echo "      Eject it in Finder and run this again to get the drag-and-drop guide." >&2
else
  hdiutil attach "$DRAFT" -noautoopen -mountpoint /Volumes/Focus >/dev/null
  # Icon positions are the centres, measured from the top-left of the window;
  # they go with the arrow drawn by dmg-background.swift.
  if ! osascript >/dev/null <<'LAYOUT'
tell application "Finder"
    tell disk "Focus"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set bounds of container window to {200, 120, 800, 548}
        set options to icon view options of container window
        set arrangement of options to not arranged
        set icon size of options to 112
        set text size of options to 13
        set background picture of options to file ".background:background.png"
        set position of item "Focus.app" of container window to {150, 170}
        set position of item "Applications" of container window to {450, 170}
        update without registering applications
        delay 2
        close
    end tell
end tell
LAYOUT
  then
    echo "NOTE: Finder would not arrange the window (it may need permission under" >&2
    echo "      System Settings → Privacy & Security → Automation). The disk image" >&2
    echo "      still works; it just has no drag-and-drop guide." >&2
  fi
  sync
  hdiutil detach /Volumes/Focus >/dev/null
fi
hdiutil convert "$DRAFT" -format UDZO -o "$DMG" >/dev/null

if [[ -n "$IDENTITY" ]]; then
  codesign --force --timestamp --sign "$IDENTITY" "$DMG"
  if [[ -n "${NOTARIZE_PROFILE:-}" ]]; then
    echo "Notarizing (keychain profile: $NOTARIZE_PROFILE)..."
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARIZE_PROFILE" --wait
    xcrun stapler staple "$DMG"
  else
    echo "  Set NOTARIZE_PROFILE (see 'xcrun notarytool store-credentials') to notarize too."
  fi
fi

echo
echo "Built $DMG"
echo "SHA-256 (send this along so people can check their download):"
shasum -a 256 "$DMG"
