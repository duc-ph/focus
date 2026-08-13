"""Configuration model: blocklist, schedule and reflection settings."""

from __future__ import annotations

import json
import re
from dataclasses import dataclass, field, asdict
from datetime import datetime, time
from pathlib import Path
from typing import List, Optional

from .duration import DurationError, parse_duration
from .fsutil import atomic_write
from .paths import config_file

DEFAULT_BLOCKLIST: List[str] = [
    "facebook.com", "www.facebook.com",
    "messenger.com", "www.messenger.com",
    "twitter.com", "www.twitter.com",
    "x.com", "www.x.com",
    "instagram.com", "www.instagram.com",
    "tiktok.com", "www.tiktok.com",
    "linkedin.com", "www.linkedin.com",
    "reddit.com", "www.reddit.com",
    "youtube.com", "www.youtube.com",
    "vnexpress.net", "www.vnexpress.net",
    "snapchat.com", "www.snapchat.com",
    "pinterest.com", "www.pinterest.com",
    "discord.com", "www.discord.com",
    "whatsapp.com", "web.whatsapp.com",
    "telegram.org", "web.telegram.org",
]

# Monday=0 ... Sunday=6 (matches datetime.weekday()).
ALL_DAYS = list(range(7))
WEEKDAYS = list(range(5))

# A conservative hostname: dot-separated labels of letters/digits/hyphens.
# Deliberately rejects whitespace, tabs and newlines so a blocklist entry can
# never inject extra lines/aliases into /etc/hosts when written by the root
# daemon (see hosts.py). No scheme, port, path or wildcard.
_HOSTNAME_RE = re.compile(
    r"^(?=.{1,253}$)(?!-)[A-Za-z0-9-]{1,63}(?<!-)(?:\.(?!-)[A-Za-z0-9-]{1,63}(?<!-))+$"
)


def is_valid_hostname(value: str) -> bool:
    return bool(_HOSTNAME_RE.match(value))


class ConfigError(ValueError):
    """Raised for malformed configuration."""


def _only_known(cls_default, data: Optional[dict]) -> dict:
    """Merge *data* over a dataclass's defaults, ignoring unknown keys.

    Prevents a malformed config (extra or misspelled keys) from raising an
    uncaught TypeError when the root daemon reconstructs the dataclass.
    """
    base = asdict(cls_default)
    return {**base, **{k: v for k, v in (data or {}).items() if k in base}}


@dataclass
class Schedule:
    """Working hours during which sites are blocked by default."""

    work_start: str = "09:00"
    work_end: str = "18:00"
    days: List[int] = field(default_factory=lambda: list(WEEKDAYS))

    @property
    def start_time(self) -> time:
        return _parse_hhmm(self.work_start)

    @property
    def end_time(self) -> time:
        return _parse_hhmm(self.work_end)

    def describe_days(self) -> str:
        names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        if sorted(self.days) == ALL_DAYS:
            return "every day"
        if sorted(self.days) == [0, 1, 2, 3, 4]:
            return "weekdays"
        return ", ".join(names[d] for d in sorted(self.days))


@dataclass
class Break:
    """Defaults for temporary unblocks (``focus off --for``)."""

    default_duration: str = "30m"


@dataclass
class Reflection:
    """Settings for the anti-bypass typing challenge on ``focus off``."""

    enabled: bool = True
    min_char_interval_ms: int = 25
    rapid_threshold: int = 3
    max_chunk_bytes: int = 4


@dataclass
class Config:
    # Blocked only during the schedule window (and by `focus on`); opened by a
    # `focus off` break.
    blocklist: List[str] = field(default_factory=lambda: list(DEFAULT_BLOCKLIST))
    # Blocked around the clock regardless of the schedule. A manual `focus off`
    # break still opens these (see daemon.active_hosts).
    always_blocklist: List[str] = field(default_factory=list)
    schedule: Schedule = field(default_factory=Schedule)
    break_: Break = field(default_factory=Break)
    reflection: Reflection = field(default_factory=Reflection)

    # ---- (de)serialisation -------------------------------------------------
    @classmethod
    def default(cls) -> "Config":
        return cls()

    @classmethod
    def from_dict(cls, data: dict) -> "Config":
        if not isinstance(data, dict):
            raise ConfigError("config root must be a JSON object")
        schedule = Schedule(**_only_known(Schedule(), data.get("schedule")))
        break_ = Break(**_only_known(Break(), data.get("break")))
        reflection = Reflection(**_only_known(Reflection(), data.get("reflection")))
        blocklist = data.get("blocklist") or list(DEFAULT_BLOCKLIST)
        if not isinstance(blocklist, list):
            raise ConfigError("blocklist must be a list of hostnames")
        always = data.get("always_blocklist") or []
        if not isinstance(always, list):
            raise ConfigError("always_blocklist must be a list of hostnames")
        cfg = cls(blocklist=list(dict.fromkeys(blocklist)),
                  always_blocklist=list(dict.fromkeys(always)),
                  schedule=schedule, break_=break_, reflection=reflection)
        cfg.validate()
        return cfg

    def to_dict(self) -> dict:
        return {
            "blocklist": self.blocklist,
            "always_blocklist": self.always_blocklist,
            "schedule": asdict(self.schedule),
            "break": asdict(self.break_),
            "reflection": asdict(self.reflection),
        }

    @classmethod
    def load(cls, path: Optional[Path] = None) -> "Config":
        path = path or config_file()
        if not path.exists():
            return cls.default()
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, OSError) as exc:
            raise ConfigError(f"could not read config at {path}: {exc}") from exc
        return cls.from_dict(data)

    def save(self, path: Optional[Path] = None) -> Path:
        path = path or config_file()
        self.validate()
        atomic_write(path, json.dumps(self.to_dict(), indent=2) + "\n")
        return path

    # ---- validation --------------------------------------------------------
    def validate(self) -> None:
        for name, entries in (("blocklist", self.blocklist),
                              ("always_blocklist", self.always_blocklist)):
            for entry in entries:
                if not isinstance(entry, str) or not is_valid_hostname(entry):
                    raise ConfigError(
                        f"invalid {name} entry {entry!r}: expected a bare hostname "
                        "like 'example.com' (no spaces, slashes, ports or newlines)"
                    )
        _parse_hhmm(self.schedule.work_start)
        _parse_hhmm(self.schedule.work_end)
        if not all(isinstance(d, int) and 0 <= d <= 6 for d in self.schedule.days):
            raise ConfigError("schedule.days must be integers 0..6 (Mon..Sun)")
        try:
            parse_duration(self.break_.default_duration)
        except DurationError as exc:
            raise ConfigError(f"break.default_duration: {exc}") from exc
        if self.reflection.min_char_interval_ms < 0:
            raise ConfigError("reflection.min_char_interval_ms must be >= 0")


def _parse_hhmm(value: str) -> time:
    try:
        parsed = datetime.strptime(value.strip(), "%H:%M")
    except (ValueError, AttributeError) as exc:
        raise ConfigError(f"invalid time {value!r}; expected HH:MM") from exc
    return parsed.time()
