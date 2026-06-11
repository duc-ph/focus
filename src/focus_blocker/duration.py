"""Parse human durations like ``30m``, ``2h``, ``1h30m`` into timedeltas."""

from __future__ import annotations

import re
from datetime import timedelta

_TOKEN = re.compile(r"(?P<value>\d+)\s*(?P<unit>[smhd]?)", re.IGNORECASE)
_UNIT_SECONDS = {"s": 1, "m": 60, "h": 3600, "d": 86400, "": 60}  # bare number = minutes


class DurationError(ValueError):
    """Raised when a duration string cannot be parsed."""


def parse_duration(text: str) -> timedelta:
    """Parse a duration string into a :class:`datetime.timedelta`.

    Accepts combinations of ``d`` (days), ``h`` (hours), ``m`` (minutes) and
    ``s`` (seconds), e.g. ``"90m"``, ``"2h"``, ``"1h30m"``. A bare number is
    interpreted as minutes (``"45"`` -> 45 minutes).
    """
    raw = (text or "").strip().lower()
    if not raw:
        raise DurationError("empty duration")

    total = 0
    consumed = 0
    for match in _TOKEN.finditer(raw):
        if not match.group(0):
            continue
        value = int(match.group("value"))
        unit = match.group("unit")
        total += value * _UNIT_SECONDS[unit]
        consumed += len(match.group(0))

    if consumed != len(raw) or total <= 0:
        raise DurationError(
            f"invalid duration: {text!r} (try '30m', '2h', '1h30m', or '45s')"
        )
    return timedelta(seconds=total)


def humanize(delta: timedelta) -> str:
    """Render a timedelta as a compact human string, e.g. ``1h 5m``."""
    seconds = int(max(delta.total_seconds(), 0))
    if seconds == 0:
        return "0s"
    days, seconds = divmod(seconds, 86400)
    hours, seconds = divmod(seconds, 3600)
    minutes, seconds = divmod(seconds, 60)
    parts = []
    if days:
        parts.append(f"{days}d")
    if hours:
        parts.append(f"{hours}h")
    if minutes:
        parts.append(f"{minutes}m")
    if seconds and not days and not hours:
        parts.append(f"{seconds}s")
    return " ".join(parts)
