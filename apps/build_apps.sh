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

echo "==> Building Spotlight apps in $DEST (focus: $FOCUS_BIN)"
build "Focus On" "on"
build "Focus Off" "off"
echo "Done. Launch \"Focus On\" / \"Focus Off\" from Spotlight."
