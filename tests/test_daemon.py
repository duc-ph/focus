from datetime import datetime, timedelta

from focus_blocker.config import Config, Schedule
from focus_blocker.daemon import active_hosts, decide, reconcile
from focus_blocker.hosts import HostsManager
from focus_blocker.state import OFF, ON, State


def make_config():
    return Config(schedule=Schedule(work_start="09:00", work_end="18:00", days=list(range(7))),
                  blocklist=["example.com"])


def hosts_for(tmp_path):
    p = tmp_path / "hosts"
    p.write_text("127.0.0.1 localhost\n", encoding="utf-8")
    return HostsManager(["example.com"], path=p)


def test_decide_schedule():
    cfg = make_config()
    st = State()
    assert decide(cfg, st, datetime(2026, 6, 11, 12, 0)) == (True, "schedule")
    assert decide(cfg, st, datetime(2026, 6, 11, 20, 0)) == (False, "schedule-idle")


def test_decide_override_beats_schedule():
    cfg = make_config()
    now = datetime(2026, 6, 11, 12, 0)  # work time -> schedule wants blocked
    st = State()
    st.set_override(OFF, now + timedelta(minutes=30), now)
    assert decide(cfg, st, now) == (False, "override:off")


def test_reconcile_blocks_during_work(tmp_path):
    cfg = make_config()
    hosts = hosts_for(tmp_path)
    st = State()
    result = reconcile(now=datetime(2026, 6, 11, 12, 0), config=cfg,
                       state=st, hosts=hosts, flush=False)
    assert result.desired_blocked and result.changed
    assert hosts.is_blocked()


def test_temporary_off_reverts_after_expiry(tmp_path):
    cfg = make_config()
    hosts = hosts_for(tmp_path)
    now = datetime(2026, 6, 11, 12, 0)

    st = State()
    st.set_override(OFF, now + timedelta(minutes=15), now)
    reconcile(now=now, config=cfg, state=st, hosts=hosts, flush=False)
    assert not hosts.is_blocked()  # temporarily open during work hours

    # After expiry the schedule takes over again.
    later = now + timedelta(minutes=16)
    reconcile(now=later, config=cfg, state=st, hosts=hosts, flush=False)
    assert hosts.is_blocked()
    assert st.mode is None  # override pruned


def test_blocklist_drift_reapplies_while_blocked(tmp_path):
    # Already blocked, still work time, but the config gained a new site.
    hosts = hosts_for(tmp_path)
    now = datetime(2026, 6, 11, 12, 0)
    reconcile(now=now, config=make_config(), state=State(), hosts=hosts, flush=False)
    assert hosts.is_blocked() and hosts.matches()

    grown = Config(schedule=Schedule(days=list(range(7))),
                   blocklist=["example.com", "facebook.com"])
    hosts.blocklist = grown.blocklist
    assert not hosts.matches()  # /etc/hosts now stale vs config
    result = reconcile(now=now, config=grown, state=State(), hosts=hosts, flush=False)
    assert result.changed
    assert hosts.matches()
    assert "127.0.0.1\tfacebook.com" in (tmp_path / "hosts").read_text()


def test_reconcile_no_change_is_noop(tmp_path):
    cfg = make_config()
    hosts = hosts_for(tmp_path)
    now = datetime(2026, 6, 11, 20, 0)  # idle -> open, already open
    result = reconcile(now=now, config=cfg, state=State(), hosts=hosts, flush=False)
    assert not result.changed
    assert not hosts.is_blocked()


# ---- always-block vs schedule-block ---------------------------------------

def make_split_config():
    return Config(
        schedule=Schedule(work_start="09:00", work_end="18:00", days=list(range(7))),
        blocklist=["scheduled.com"],
        always_blocklist=["always.com"],
    )


def test_active_hosts_idle_keeps_always_only():
    active, reason = active_hosts(make_split_config(), State(), datetime(2026, 6, 11, 20, 0))
    assert active == ["always.com"]
    assert reason == "schedule-idle"


def test_active_hosts_worktime_blocks_both():
    active, reason = active_hosts(make_split_config(), State(), datetime(2026, 6, 11, 12, 0))
    assert set(active) == {"always.com", "scheduled.com"}
    assert reason == "schedule"


def test_break_opens_everything_including_always():
    now = datetime(2026, 6, 11, 12, 0)
    st = State()
    st.set_override(OFF, now + timedelta(minutes=30), now)
    active, reason = active_hosts(make_split_config(), st, now)
    assert active == []
    assert reason == "override:off"


def test_force_on_blocks_both_even_when_idle():
    now = datetime(2026, 6, 11, 20, 0)  # outside work hours
    st = State()
    st.set_override(ON, None, now)
    active, _ = active_hosts(make_split_config(), st, now)
    assert set(active) == {"always.com", "scheduled.com"}


def test_reconcile_idle_writes_always_but_not_scheduled(tmp_path):
    hosts = hosts_for(tmp_path)
    now = datetime(2026, 6, 11, 20, 0)  # idle
    result = reconcile(now=now, config=make_split_config(), state=State(),
                       hosts=hosts, flush=False)
    assert result.changed and hosts.is_blocked()
    text = (tmp_path / "hosts").read_text()
    assert "always.com" in text
    assert "scheduled.com" not in text
