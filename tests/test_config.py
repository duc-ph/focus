import pytest

from focus_blocker.config import Config, ConfigError, Schedule


def test_default_roundtrip(tmp_path):
    path = tmp_path / "config.json"
    cfg = Config.default()
    cfg.save(path)
    loaded = Config.load(path)
    assert loaded.schedule.work_start == "09:00"
    assert loaded.schedule.work_end == "18:00"
    assert "x.com" in loaded.blocklist


def test_load_missing_returns_default(tmp_path):
    cfg = Config.load(tmp_path / "absent.json")
    assert cfg.schedule.work_end == "18:00"


def test_partial_config_merges_defaults(tmp_path):
    path = tmp_path / "config.json"
    path.write_text('{"schedule": {"work_end": "17:00"}}', encoding="utf-8")
    cfg = Config.load(path)
    assert cfg.schedule.work_start == "09:00"   # default preserved
    assert cfg.schedule.work_end == "17:00"     # override applied
    assert cfg.blocklist                        # default blocklist present


def test_invalid_time_rejected():
    with pytest.raises(ConfigError):
        Config(schedule=Schedule(work_start="25:00")).validate()


def test_invalid_day_rejected():
    with pytest.raises(ConfigError):
        Config(schedule=Schedule(days=[0, 9])).validate()


def test_describe_days():
    assert Schedule(days=[0, 1, 2, 3, 4]).describe_days() == "weekdays"
    assert Schedule(days=list(range(7))).describe_days() == "every day"
    assert Schedule(days=[5, 6]).describe_days() == "Sat, Sun"
