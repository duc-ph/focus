"""Configuration model: blocklist, schedule and reflection settings."""

from __future__ import annotations

import json
from dataclasses import dataclass, field, asdict
from datetime import datetime, time
from pathlib import Path
from typing import List, Optional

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


class ConfigError(ValueError):
    """Raised for malformed configuration."""


@dataclass
class Schedule:
    """Working hours during which sites are blocked by default."""

    work_start: str = "09:00"
    work_end: str = "18:00"
    days: List[int] = field(default_factory=lambda: list(ALL_DAYS))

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
class Reflection:
    """Settings for the anti-bypass typing challenge on ``focus off``."""

    enabled: bool = True
    min_char_interval_ms: int = 25
    rapid_threshold: int = 3
    max_chunk_bytes: int = 4


@dataclass
class Config:
    blocklist: List[str] = field(default_factory=lambda: list(DEFAULT_BLOCKLIST))
    schedule: Schedule = field(default_factory=Schedule)
    reflection: Reflection = field(default_factory=Reflection)

    # ---- (de)serialisation -------------------------------------------------
    @classmethod
    def default(cls) -> "Config":
        return cls()

    @classmethod
    def from_dict(cls, data: dict) -> "Config":
        schedule = Schedule(**{**asdict(Schedule()), **(data.get("schedule") or {})})
        reflection = Reflection(**{**asdict(Reflection()), **(data.get("reflection") or {})})
        blocklist = data.get("blocklist") or list(DEFAULT_BLOCKLIST)
        cfg = cls(blocklist=list(dict.fromkeys(blocklist)), schedule=schedule, reflection=reflection)
        cfg.validate()
        return cfg

    def to_dict(self) -> dict:
        return {
            "blocklist": self.blocklist,
            "schedule": asdict(self.schedule),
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
        _parse_hhmm(self.schedule.work_start)
        _parse_hhmm(self.schedule.work_end)
        if not all(0 <= d <= 6 for d in self.schedule.days):
            raise ConfigError("schedule.days must be integers 0..6 (Mon..Sun)")
        if self.reflection.min_char_interval_ms < 0:
            raise ConfigError("reflection.min_char_interval_ms must be >= 0")


def _parse_hhmm(value: str) -> time:
    try:
        parsed = datetime.strptime(value.strip(), "%H:%M")
    except (ValueError, AttributeError) as exc:
        raise ConfigError(f"invalid time {value!r}; expected HH:MM") from exc
    return parsed.time()
