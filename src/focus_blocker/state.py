"""Runtime state: the manual override and its optional expiry.

The override is what makes *temporary off* work. ``focus off --for 30m`` writes
an ``off`` override with ``expires_at`` 30 minutes out; the daemon prunes it
once expired and the schedule takes over again.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Optional

from .fsutil import atomic_write
from .paths import state_file

# Override modes.
ON = "on"     # force blocked
OFF = "off"   # force unblocked
VALID_MODES = (ON, OFF)


def _iso(dt: Optional[datetime]) -> Optional[str]:
    return dt.isoformat(timespec="seconds") if dt else None


def _parse(value: Optional[str]) -> Optional[datetime]:
    return datetime.fromisoformat(value) if value else None


@dataclass
class State:
    mode: Optional[str] = None          # ON / OFF / None (follow schedule)
    expires_at: Optional[datetime] = None
    last_applied: Optional[str] = None  # "blocked" / "unblocked" / None
    updated_at: Optional[datetime] = None

    # ---- (de)serialisation -------------------------------------------------
    @classmethod
    def load(cls, path: Optional[Path] = None) -> "State":
        path = path or state_file()
        if not path.exists():
            return cls()
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
            override = data.get("override") or {}
            mode = override.get("mode")
            return cls(
                mode=mode if mode in VALID_MODES else None,
                expires_at=_parse(override.get("expires_at")),
                last_applied=data.get("last_applied"),
                updated_at=_parse(data.get("updated_at")),
            )
        except (json.JSONDecodeError, OSError, ValueError, TypeError, AttributeError):
            # Corrupt/hand-edited state must never crash a root reconcile tick;
            # fall back to "no override" and let the schedule take over.
            return cls()

    def to_dict(self) -> dict:
        return {
            "override": {"mode": self.mode, "expires_at": _iso(self.expires_at)},
            "last_applied": self.last_applied,
            "updated_at": _iso(self.updated_at),
        }

    def save(self, path: Optional[Path] = None) -> Path:
        path = path or state_file()
        atomic_write(path, json.dumps(self.to_dict(), indent=2) + "\n")
        return path

    # ---- override logic ----------------------------------------------------
    def set_override(self, mode: str, expires_at: Optional[datetime], now: datetime) -> None:
        if mode not in VALID_MODES:
            raise ValueError(f"invalid override mode: {mode!r}")
        self.mode = mode
        self.expires_at = expires_at
        self.updated_at = now

    def clear_override(self, now: datetime) -> None:
        self.mode = None
        self.expires_at = None
        self.updated_at = now

    def is_expired(self, now: datetime) -> bool:
        return self.mode is not None and self.expires_at is not None and now >= self.expires_at

    def prune(self, now: datetime) -> bool:
        """Clear an expired override. Returns True if state changed."""
        if self.is_expired(now):
            self.clear_override(now)
            return True
        return False

    def effective_mode(self, now: datetime) -> Optional[str]:
        """Active override mode, or None if absent/expired."""
        if self.mode is None or self.is_expired(now):
            return None
        return self.mode

    def remaining(self, now: datetime):
        """Timedelta until the override expires, or None if permanent/absent."""
        if self.effective_mode(now) is None or self.expires_at is None:
            return None
        return self.expires_at - now
