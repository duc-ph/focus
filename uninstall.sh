#!/usr/bin/env bash
#
# Remove the launchd daemon, unblock all sites, and uninstall the package.
#
# Usage: ./uninstall.sh
#
set -euo pipefail

FOCUS_BIN="$(command -v focus || true)"
if [[ -n "${FOCUS_BIN}" ]]; then
  echo "==> Removing launchd daemon and unblocking sites (requires sudo)..."
  sudo "${FOCUS_BIN}" uninstall || true
fi

echo "==> Uninstalling the Python package..."
python3 -m pip uninstall -y focus-blocker || true

echo "Done."
