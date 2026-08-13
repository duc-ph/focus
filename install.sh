#!/usr/bin/env bash
#
# Install focus: the `focus` CLI plus the launchd schedule daemon.
#
# Usage: ./install.sh
#
set -euo pipefail

cd "$(dirname "$0")"

echo "==> Installing the focus package..."
# Try a normal install; fall back to --user, then --break-system-packages for
# externally-managed (PEP 668) interpreters like Homebrew Python.
if ! python3 -m pip install . 2>/dev/null; then
  if ! python3 -m pip install --user . 2>/dev/null; then
    python3 -m pip install --break-system-packages .
  fi
fi

FOCUS_BIN="$(command -v focus || true)"
if [[ -z "${FOCUS_BIN}" ]]; then
  echo "!! 'focus' is not on your PATH yet."
  echo "   Add your Python user bin dir to PATH, e.g.:"
  echo "     export PATH=\"\$(python3 -m site --user-base)/bin:\$PATH\""
  echo "   then re-run: sudo focus install"
  exit 1
fi

echo "==> Installing the launchd daemon (requires sudo)..."
sudo "${FOCUS_BIN}" install

echo
echo "Done. Now build and launch the Focus menu-bar app:"
echo "  packaging/menubar/build.sh --login"
echo "Turn blocking on/off and edit the schedule from the menu-bar app."
