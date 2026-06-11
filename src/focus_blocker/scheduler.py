"""Decide whether the schedule wants sites blocked at a given moment."""

from __future__ import annotations

from datetime import datetime, time

from .config import Schedule


def is_work_time(schedule: Schedule, now: datetime) -> bool:
    """Return True if *now* falls inside the configured work window.

    Handles windows that wrap past midnight (start > end), so an evening
    schedule like 22:00–06:00 is supported even though the default is 09–18.
    """
    if now.weekday() not in schedule.days:
        return False

    start = schedule.start_time
    end = schedule.end_time
    current = now.time()

    if start == end:
        return False  # zero-length window blocks nothing
    if start < end:
        return start <= current < end
    # Overnight window, e.g. 22:00 -> 06:00.
    return current >= start or current < end


def next_boundary(schedule: Schedule, now: datetime) -> time:
    """Return the next schedule edge (start or end) as a time-of-day.

    Used only for human-friendly status output.
    """
    return schedule.end_time if is_work_time(schedule, now) else schedule.start_time
