from datetime import datetime, timedelta

from focus_blocker.state import OFF, ON, State


def test_set_and_load_roundtrip(tmp_path):
    path = tmp_path / "state.json"
    now = datetime(2026, 6, 11, 12, 0)
    st = State()
    st.set_override(OFF, now + timedelta(minutes=30), now)
    st.save(path)

    loaded = State.load(path)
    assert loaded.mode == OFF
    assert loaded.expires_at == now + timedelta(minutes=30)


def test_effective_mode_expiry():
    now = datetime(2026, 6, 11, 12, 0)
    st = State()
    st.set_override(OFF, now + timedelta(minutes=10), now)

    assert st.effective_mode(now) == OFF
    assert st.effective_mode(now + timedelta(minutes=5)) == OFF
    # At/after expiry it no longer applies.
    assert st.effective_mode(now + timedelta(minutes=10)) is None
    assert st.effective_mode(now + timedelta(minutes=11)) is None


def test_permanent_override_never_expires():
    now = datetime(2026, 6, 11, 12, 0)
    st = State()
    st.set_override(ON, None, now)
    assert st.effective_mode(now + timedelta(days=365)) == ON
    assert st.remaining(now) is None


def test_prune_clears_expired():
    now = datetime(2026, 6, 11, 12, 0)
    st = State()
    st.set_override(OFF, now + timedelta(minutes=10), now)

    assert st.prune(now) is False           # not yet expired
    assert st.prune(now + timedelta(minutes=11)) is True
    assert st.mode is None


def test_remaining():
    now = datetime(2026, 6, 11, 12, 0)
    st = State()
    st.set_override(OFF, now + timedelta(minutes=30), now)
    assert st.remaining(now) == timedelta(minutes=30)


def test_missing_file_defaults(tmp_path):
    st = State.load(tmp_path / "nope.json")
    assert st.mode is None
    assert st.effective_mode(datetime(2026, 6, 11, 12, 0)) is None
