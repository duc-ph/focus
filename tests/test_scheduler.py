from datetime import datetime

from focus_blocker.config import Schedule
from focus_blocker.scheduler import is_work_time


def dt(y, m, d, hh, mm=0):
    return datetime(y, m, d, hh, mm)


def test_inside_work_hours():
    sched = Schedule(work_start="09:00", work_end="18:00", days=list(range(7)))
    # 2026-06-11 is a Thursday.
    assert is_work_time(sched, dt(2026, 6, 11, 9, 0))
    assert is_work_time(sched, dt(2026, 6, 11, 13, 30))
    assert not is_work_time(sched, dt(2026, 6, 11, 18, 0))   # end is exclusive
    assert not is_work_time(sched, dt(2026, 6, 11, 8, 59))
    assert not is_work_time(sched, dt(2026, 6, 11, 22, 0))


def test_day_filtering():
    weekdays = Schedule(work_start="09:00", work_end="18:00", days=[0, 1, 2, 3, 4])
    saturday = dt(2026, 6, 13, 12, 0)   # Saturday
    assert not is_work_time(weekdays, saturday)
    thursday = dt(2026, 6, 11, 12, 0)
    assert is_work_time(weekdays, thursday)


def test_overnight_window():
    night = Schedule(work_start="22:00", work_end="06:00", days=list(range(7)))
    assert is_work_time(night, dt(2026, 6, 11, 23, 0))
    assert is_work_time(night, dt(2026, 6, 11, 2, 0))
    assert not is_work_time(night, dt(2026, 6, 11, 12, 0))


def test_zero_length_window():
    sched = Schedule(work_start="09:00", work_end="09:00", days=list(range(7)))
    assert not is_work_time(sched, dt(2026, 6, 11, 9, 0))
