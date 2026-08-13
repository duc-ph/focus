"""Reconciliation engine + foreground daemon loop.

``reconcile`` is the single source of truth: given the current time, config and
state, it computes whether sites *should* be blocked and makes the hosts file
match. The launchd job calls ``tick`` once a minute; ``run_foreground`` is the
same loop for manual/testing use.
"""

from __future__ import annotations

import logging
import signal
import time as _time
from dataclasses import dataclass
from datetime import datetime
from typing import Optional

from .config import Config
from .dns import flush_dns
from .hosts import HostsManager
from .scheduler import is_work_time
from .state import OFF, ON, State

log = logging.getLogger("focus")


@dataclass
class ReconcileResult:
    desired_blocked: bool
    was_blocked: bool
    changed: bool
    reason: str  # "override:on" / "override:off" / "schedule" / "schedule-idle"

    @property
    def applied(self) -> str:
        return "blocked" if self.desired_blocked else "unblocked"


def decide(config: Config, state: State, now: datetime) -> tuple[bool, str]:
    """Return (schedule_list_blocked, reason) without touching the filesystem.

    This is the decision for the *schedule* blocklist. The always-block list is
    handled separately in :func:`active_hosts`; see there for the full picture.
    """
    mode = state.effective_mode(now)
    if mode == OFF:
        return False, "override:off"
    if mode == ON:
        return True, "override:on"
    if is_work_time(config.schedule, now):
        return True, "schedule"
    return False, "schedule-idle"


def active_hosts(config: Config, state: State, now: datetime) -> tuple[list[str], str]:
    """Return (hostnames_to_block, reason) — the full set that should be in the
    hosts file right now.

    - ``focus off`` break (override:off): block nothing — a break opens
      everything, including the always-block list.
    - ``focus on`` / within the schedule window: block always + schedule lists.
    - schedule-idle (outside work hours, no override): block the always-block
      list only; the schedule list is open.
    """
    scheduled, reason = decide(config, state, now)
    if reason == "override:off":
        return [], reason
    if scheduled:
        merged = list(config.always_blocklist) + list(config.blocklist)
        return list(dict.fromkeys(merged)), reason
    return list(dict.fromkeys(config.always_blocklist)), reason


def reconcile(
    now: Optional[datetime] = None,
    config: Optional[Config] = None,
    state: Optional[State] = None,
    hosts: Optional[HostsManager] = None,
    *,
    apply: bool = True,
    flush: bool = True,
) -> ReconcileResult:
    now = now or datetime.now()
    config = config or Config.load()
    state = state if state is not None else State.load()

    state_changed = state.prune(now)
    active, reason = active_hosts(config, state, now)
    # The active set is the source of truth for what the hosts file should list;
    # point the manager at it (a caller-supplied manager keeps its path).
    if hosts is None:
        hosts = HostsManager(active)
    else:
        hosts.blocklist = list(dict.fromkeys(active))
    desired = bool(active)
    was_blocked = hosts.is_blocked()

    # Re-apply not only when the blocked/unblocked state flips, but also when
    # the blocklist drifted from the live config (e.g. sites added/removed).
    if desired:
        changed = not was_blocked or not hosts.matches()
    else:
        changed = was_blocked

    if apply and changed:
        if desired:
            hosts.block()
        else:
            hosts.unblock()
        if flush:
            flush_dns()
        state.last_applied = "blocked" if desired else "unblocked"
        state_changed = True
        log.info("%s sites (%s)", "Blocked" if desired else "Unblocked", reason)

    if apply and state_changed:
        state.save()

    return ReconcileResult(desired, was_blocked, changed and apply, reason)


def tick() -> ReconcileResult:
    """One reconciliation pass — the launchd entry point."""
    return reconcile()


def run_foreground(interval: int = 60) -> None:
    """Run reconciliation every *interval* seconds until signalled."""
    stop = {"flag": False}

    def _handle(signum, _frame):
        log.info("Received signal %s — stopping daemon", signum)
        stop["flag"] = True

    signal.signal(signal.SIGINT, _handle)
    signal.signal(signal.SIGTERM, _handle)

    log.info("focus daemon started (interval=%ss)", interval)
    while not stop["flag"]:
        try:
            reconcile()
        except Exception:  # never let one bad pass kill the daemon
            log.exception("reconcile failed")
        # Sleep in short slices so signals are handled promptly.
        slept = 0
        while slept < interval and not stop["flag"]:
            _time.sleep(min(1, interval - slept))
            slept += 1
    log.info("focus daemon stopped")
