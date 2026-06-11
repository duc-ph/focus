"""Filesystem locations used by focus.

All paths can be overridden with environment variables, which keeps the
test-suite (and CI) entirely off the real system files:

    FOCUS_CONFIG   -> config.json
    FOCUS_STATE    -> state.json
    FOCUS_LOG_DIR  -> directory for log files
"""

from __future__ import annotations

import os
from pathlib import Path

# Defaults live under the standard /usr/local hierarchy so a root-owned
# launchd daemon and the user CLI can share them.
DEFAULT_CONFIG_DIR = Path("/usr/local/etc/focus")
DEFAULT_STATE_DIR = Path("/usr/local/var/focus")

LAUNCHD_LABEL = "com.ducpham.focus.daemon"
LAUNCHD_PLIST = Path("/Library/LaunchDaemons") / f"{LAUNCHD_LABEL}.plist"


def config_file() -> Path:
    override = os.environ.get("FOCUS_CONFIG")
    return Path(override) if override else DEFAULT_CONFIG_DIR / "config.json"


def state_file() -> Path:
    override = os.environ.get("FOCUS_STATE")
    return Path(override) if override else DEFAULT_STATE_DIR / "state.json"


def log_dir() -> Path:
    override = os.environ.get("FOCUS_LOG_DIR")
    return Path(override) if override else DEFAULT_STATE_DIR


def log_file() -> Path:
    return log_dir() / "focus.log"


def ensure_dirs() -> None:
    """Create the config/state/log directories (requires root for defaults)."""
    for path in {config_file().parent, state_file().parent, log_dir()}:
        path.mkdir(parents=True, exist_ok=True)
