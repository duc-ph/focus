#!/usr/bin/env bash
#
# Build "Focus On.app" and "Focus Off.app" into ~/Applications so the commands
# are launchable from Spotlight. Each app opens Terminal and runs the matching
# `focus` command — Terminal is required so the `focus off` reflection typing
# challenge (and the sudo prompt) can be shown.
#
# Usage: ./build_apps.sh [DEST_DIR]   (default: ~/Applications)
#
set -euo pipefail

DEST="${1:-$HOME/Applications}"
mkdir -p "$DEST"

FOCUS_BIN="$(command -v focus || echo /usr/local/bin/focus)"

build() {
  local name="$1" arg="$2"
  local app="$DEST/$name.app"
  rm -rf "$app"
  osacompile -o "$app" -e "
    tell application \"Terminal\"
      activate
      do script \"clear; '$FOCUS_BIN' $arg\"
    end tell
  "
  echo "  built $app  ->  focus $arg"
}

# "Focus Break": prompt for a duration, then temporarily unblock for that long.
# The override auto-reverts to the schedule when it expires (daemon enforces it).
build_break() {
  local app="$DEST/Focus Break.app"
  rm -rf "$app"
  osacompile -o "$app" -e "
    set dur to text returned of (display dialog \"Unblock for how long? (e.g. 15m, 30m, 1h)\" default answer \"30m\" with title \"Focus Break\" buttons {\"Cancel\", \"Take break\"} default button \"Take break\")
    tell application \"Terminal\"
      activate
      do script \"clear; '$FOCUS_BIN' off --for \" & quoted form of dur
    end tell
  "
  echo "  built $app  ->  focus off --for <prompted>"
}

echo "==> Building Spotlight apps in $DEST (focus: $FOCUS_BIN)"
build "Focus On" "on"
build "Focus Off" "off"
build_break
echo "Done. Launch \"Focus On\" / \"Focus Off\" / \"Focus Break\" from Spotlight."
