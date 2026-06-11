"""Flush the macOS DNS cache so hosts-file changes take effect immediately."""

from __future__ import annotations

import platform
import subprocess


def flush_dns() -> None:
    """Best-effort flush of the system resolver cache (macOS only)."""
    if platform.system() != "Darwin":
        return
    for cmd in (["dscacheutil", "-flushcache"], ["killall", "-HUP", "mDNSResponder"]):
        try:
            subprocess.run(cmd, check=False, capture_output=True)
        except OSError:
            pass  # tool missing or insufficient privileges — non-fatal
