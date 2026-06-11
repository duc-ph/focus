from datetime import timedelta

import pytest

from focus_blocker.duration import DurationError, humanize, parse_duration


@pytest.mark.parametrize(
    "text, seconds",
    [
        ("30m", 1800),
        ("2h", 7200),
        ("1h30m", 5400),
        ("45s", 45),
        ("45", 2700),       # bare number = minutes
        ("1d", 86400),
        ("1h30m15s", 5415),
    ],
)
def test_parse_valid(text, seconds):
    assert parse_duration(text) == timedelta(seconds=seconds)


@pytest.mark.parametrize("text", ["", "  ", "abc", "10x", "-5m", "1h30x", "0", "0m"])
def test_parse_invalid(text):
    with pytest.raises(DurationError):
        parse_duration(text)


def test_humanize():
    assert humanize(timedelta(minutes=90)) == "1h 30m"
    assert humanize(timedelta(seconds=45)) == "45s"
    assert humanize(timedelta(0)) == "0s"
    assert humanize(timedelta(days=1, hours=2)) == "1d 2h"
