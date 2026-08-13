import pytest


@pytest.fixture(autouse=True)
def _isolate_focus_paths(tmp_path, monkeypatch):
    """Point config/state/logs at a per-test tmp dir so nothing touches the
    real /usr/local/focus files. These env overrides are honoured because the
    test process is non-root (paths.py ignores them only when euid == 0).
    Individual tests that set their own FOCUS_* still win — their monkeypatch
    runs after this fixture.
    """
    monkeypatch.setenv("FOCUS_CONFIG", str(tmp_path / "config.json"))
    monkeypatch.setenv("FOCUS_STATE", str(tmp_path / "state.json"))
    monkeypatch.setenv("FOCUS_LOG_DIR", str(tmp_path))
    monkeypatch.setenv("FOCUS_LIB_DIR", str(tmp_path / "lib"))
