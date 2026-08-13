"""Private command interface for the Focus engine.

This is the headless engine the Focus menu-bar app and the launchd daemon
invoke as a subprocess — it is not a human-facing terminal tool. The app runs
the reflection challenge natively and calls these commands to read state and
apply changes as root; launchd calls ``tick`` every minute. Output meant for
the app is JSON on stdout.
"""

from __future__ import annotations

import argparse
import logging
import os
import sys
from datetime import datetime
from pathlib import Path
from typing import NoReturn, Optional

from . import __version__
from .config import Config, ConfigError
from .daemon import active_hosts, reconcile, run_foreground, tick
from .duration import DurationError, parse_duration
from .hosts import HostsManager
from .paths import config_file, ensure_dirs, log_file, purge, state_file
from .state import OFF, ON, State

_SUDO = "/usr/bin/sudo"


# --------------------------------------------------------------------------
# helpers
# --------------------------------------------------------------------------
def _die(message: str, code: int = 1) -> NoReturn:
    print(f"focus: error: {message}", file=sys.stderr)
    raise SystemExit(code)


def _is_root() -> bool:
    return os.geteuid() == 0


def _root_argv(extra: Optional[list[str]], bootstrap: bool) -> list[str]:
    """Build the ``sudo`` argv for re-execing the current command as root.

    Prefer the *validated root-owned* command recorded in the installed
    LaunchDaemon plist (a root-owned interpreter running the vendored launcher
    in isolated mode). This is the whole point: a routine ``focus on`` / ``off``
    must never execute code from the user-writable location focus happens to be
    installed in (``/opt/homebrew``, ``~/miniforge3``, a venv in ``$HOME``, …),
    because a non-root process could overwrite it and inherit root the next time
    the user authenticates. Only ``bootstrap`` (``focus install``, or any
    command run before the daemon exists) executes the current interpreter as
    root — the irreducible install-time trust — and even then we refuse the
    always-unsafe cases (symlink / world-writable interpreter).
    """
    from . import service

    root_cmd = None if bootstrap else service.installed_root_command()
    if root_cmd is not None:
        prog = list(root_cmd)
    else:
        try:
            service.assert_bootstrap_program_safe(Path(sys.executable))
        except service.InsecureProgramError as exc:
            _die(f"refusing to run an unsafe interpreter as root: {exc}")
        prog = [sys.executable, "-m", "focus_blocker"]
    argv = [_SUDO, *prog, *sys.argv[1:]]
    if extra:
        argv += extra
    return argv


def _reexec_root(extra: Optional[list[str]] = None, *, bootstrap: bool = False) -> None:
    """Re-run the current command as root. Does not return on success.

    See :func:`_root_argv` for how the root *program* is chosen. We deliberately
    do NOT use ``sudo -E``: preserving the caller's environment would carry
    attacker-controllable values (PATH, PYTHONPATH, FOCUS_*) into the root
    process. Combined with the vendored launcher's isolated mode (``-I``),
    nothing attacker-controlled — neither environment nor user-writable code —
    crosses the privilege boundary. *extra* appends internal flags (e.g.
    ``--assume-reflected``) telling the root pass the interactive challenge was
    already completed as the unprivileged user.
    """
    if _is_root():
        return
    argv = _root_argv(extra, bootstrap)
    try:
        os.execv(_SUDO, argv)
    except OSError as exc:
        _die(f"could not escalate with sudo: {exc}")


def _load_config() -> Config:
    try:
        return Config.load()
    except ConfigError as exc:
        _die(str(exc))


def _setup_logging() -> None:
    handlers: list[logging.Handler] = [logging.StreamHandler(sys.stderr)]
    if _is_root():
        try:
            ensure_dirs()
            handlers.append(logging.FileHandler(log_file()))
        except OSError:
            pass
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
        handlers=handlers,
    )


def _apply_override(mode: str, duration_text: Optional[str]) -> None:
    """Set an override (root) and apply it immediately."""
    now = datetime.now()
    expires = None
    if duration_text:
        try:
            expires = now + parse_duration(duration_text)
        except DurationError as exc:
            _die(str(exc))

    ensure_dirs()
    state = State.load()
    state.set_override(mode, expires, now)
    state.save()
    reconcile(now=now, state=state)


# --------------------------------------------------------------------------
# command handlers
# --------------------------------------------------------------------------
def cmd_on(args: argparse.Namespace) -> None:
    if not _is_root():
        _reexec_root()
    _apply_override(ON, args.for_)


def cmd_off(args: argparse.Namespace) -> None:
    # The unblock friction (reflection paragraph → purpose → acknowledgement)
    # runs natively in the Focus app, which then calls this with
    # `--assume-reflected`. The engine only applies; it never runs the challenge
    # itself. A bare `off` is refused so the friction can't be skipped by typing
    # a command. (`--assume-reflected` is honoured only when already root — a
    # non-root caller can't use it to bypass anything the app didn't already do.)
    if not (getattr(args, "assume_reflected", False) and _is_root()):
        _die("unblocking is done from the Focus app (it runs the reflection challenge)")
    _apply_override(OFF, args.for_)


def cmd_auto(args: argparse.Namespace) -> None:
    if not _is_root():
        _reexec_root()
    ensure_dirs()
    now = datetime.now()
    state = State.load()
    state.clear_override(now)
    state.save()
    reconcile(now=now, state=state)


def cmd_status(args: argparse.Namespace) -> None:
    # Machine-readable status for the app; this is the engine's only status path.
    import json
    print(json.dumps(_status_payload()))


def cmd_tick(args: argparse.Namespace) -> None:
    # Invoked by launchd as root. If a user runs it directly, escalate.
    if not _is_root():
        _reexec_root()
    try:
        result = tick()
    except ConfigError as exc:
        # A malformed/hostile config must not crash the root daemon; skip this
        # pass and leave the hosts file as-is until the config is valid again.
        logging.getLogger("focus").error("skipping tick — invalid config: %s", exc)
        return
    if args.verbose:
        print(f"reason={result.reason} desired={result.applied} changed={result.changed}")


def cmd_daemon(args: argparse.Namespace) -> None:
    if not _is_root():
        _reexec_root()
    run_foreground(interval=args.interval)


def cmd_install(args: argparse.Namespace) -> None:
    from . import service

    if not _is_root():
        # Bootstrap: install must run the *current* (freshly installed/upgraded)
        # code as root so it can vendor that code into the root-owned snapshot.
        # Every other privileged command re-execs through the vendored copy.
        _reexec_root(bootstrap=True)
    ensure_dirs()
    # Seed a config file on first install so it's easy to edit.
    if not config_file().exists():
        Config.default().save()
    plist = service.install(interval=args.interval)
    print(f"✓ Installed launchd daemon -> {plist}")
    print(f"  Config: {config_file()}")
    print(f"  State:  {state_file()}")


def cmd_uninstall(args: argparse.Namespace) -> None:
    from . import service

    if not _is_root():
        _reexec_root()
    removed = service.uninstall()
    # Leave the schedule's effect off: clear override and unblock.
    config = _load_config()
    HostsManager(config.blocklist).unblock()
    state = State.load()
    state.clear_override(datetime.now())
    state.save()
    print("✓ Daemon removed and sites unblocked." if removed
          else "Daemon was not installed; sites unblocked.")

    if args.purge:
        gone = purge()
        for path in gone:
            print(f"  removed {path}")
        print("✓ Config, state and logs purged.")


def cmd_config(args: argparse.Namespace) -> None:
    path = config_file()
    if args.path:
        print(path)
        return
    if args.import_:
        # Validate and persist a full config supplied as a JSON file. This is
        # how the menu-bar settings window saves: it writes the edited config to
        # a temp file and runs `config --import` via the macOS admin prompt.
        # Config.load() parses and validates; save() writes the root-owned file.
        if not _is_root():
            _reexec_root()
        try:
            cfg = Config.load(Path(args.import_))
        except ConfigError as exc:
            _die(str(exc))
        ensure_dirs()
        cfg.save()
        print(f"Saved config -> {path}")
        return
    if args.init:
        if not _is_root():
            _reexec_root()
        ensure_dirs()
        Config.default().save()
        print(f"Wrote default config -> {path}")
        return
    config = _load_config()
    import json
    if args.get:
        value = config.to_dict()
        for key in args.get.split("."):
            if not isinstance(value, dict) or key not in value:
                _die(f"unknown config key: {args.get}")
            value = value[key]
        print(value if isinstance(value, str) else json.dumps(value))
        return
    # Default (no flag): print the effective config as JSON, same as --show.
    print(json.dumps(config.to_dict(), indent=2))


def cmd_reflection(args: argparse.Namespace) -> None:
    """Print one reflection paragraph. The Focus app calls this so its native
    challenge draws from the same set of paragraphs (single source of truth)."""
    import random
    from .reflections import REFLECTION_PARAGRAPHS
    print(random.choice(REFLECTION_PARAGRAPHS))


def cmd_version(args: argparse.Namespace) -> None:
    print(f"focus {__version__}")


# --------------------------------------------------------------------------
# status
# --------------------------------------------------------------------------
def _status_payload() -> dict:
    """Machine-readable status for the Focus app."""
    now = datetime.now()
    config = _load_config()
    state = State.load()
    hosts = HostsManager(config.blocklist)

    try:
        blocked = hosts.is_blocked()
    except PermissionError:
        blocked = None

    active, reason = active_hosts(config, state, now)
    mode = state.effective_mode(now)
    remaining = state.remaining(now)
    sched = config.schedule
    return {
        "status": "unknown" if blocked is None else ("blocked" if blocked else "open"),
        "override": {
            "mode": mode,  # "on" / "off" / None
            "remaining_seconds": int(remaining.total_seconds()) if remaining else None,
        },
        "reason": reason,
        "schedule": {
            "work_start": sched.work_start,
            "work_end": sched.work_end,
            "days": sched.describe_days(),
        },
        "always_sites": len(config.always_blocklist),
        "scheduled_sites": len(config.blocklist),
        "active_sites": len(active),
        "version": __version__,
    }


# --------------------------------------------------------------------------
# parser
# --------------------------------------------------------------------------
def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="focus",
        description="Scheduled, friction-based social media blocker.",
    )
    parser.add_argument("-V", "--version", action="store_true", help="print version and exit")
    sub = parser.add_subparsers(dest="command")

    p_on = sub.add_parser("on", help="block sites now (optionally for a duration)")
    p_on.add_argument("--for", dest="for_", metavar="DURATION",
                      help="auto-revert after e.g. 30m, 2h, 1h30m")
    p_on.set_defaults(func=cmd_on)

    p_off = sub.add_parser("off", help="unblock sites (temporary with --for)")
    p_off.add_argument("--for", dest="for_", metavar="DURATION",
                       help="temporary off; revert to schedule after e.g. 30m, 2h")
    # Internal: apply without the challenge. Honoured only when already root
    # (the challenge was completed unprivileged, or natively by the GUI).
    p_off.add_argument("--assume-reflected", dest="assume_reflected",
                       action="store_true", help=argparse.SUPPRESS)
    p_off.set_defaults(func=cmd_off)

    p_auto = sub.add_parser("auto", help="clear override and follow the schedule")
    p_auto.set_defaults(func=cmd_auto)

    p_status = sub.add_parser("status", help="emit machine-readable status as JSON")
    # --json accepted for backward compatibility; status is always JSON now.
    p_status.add_argument("--json", action="store_true", help=argparse.SUPPRESS)
    p_status.set_defaults(func=cmd_status)

    p_install = sub.add_parser("install", help="install the launchd schedule daemon")
    p_install.add_argument("--interval", type=int, default=60,
                           help="reconcile interval in seconds (default 60)")
    p_install.set_defaults(func=cmd_install)

    p_uninstall = sub.add_parser("uninstall", help="remove the daemon and unblock")
    p_uninstall.add_argument("--purge", action="store_true",
                             help="also delete config, state and logs")
    p_uninstall.set_defaults(func=cmd_uninstall)

    p_daemon = sub.add_parser("daemon", help="run the reconcile loop in the foreground")
    p_daemon.add_argument("--interval", type=int, default=60)
    p_daemon.set_defaults(func=cmd_daemon)

    p_tick = sub.add_parser("tick", help="run one reconcile pass (used by launchd)")
    p_tick.add_argument("-v", "--verbose", action="store_true")
    p_tick.set_defaults(func=cmd_tick)

    p_config = sub.add_parser("config", help="inspect or import config (used by the app)")
    p_config.add_argument("--show", action="store_true", help="print the effective config as JSON")
    p_config.add_argument("--get", metavar="KEY",
                          help="print one value by dotted key, e.g. break.default_duration")
    p_config.add_argument("--path", action="store_true", help="print the config file path")
    p_config.add_argument("--init", action="store_true", help="write the default config file")
    p_config.add_argument("--import", dest="import_", metavar="FILE",
                          help="validate and save config from a JSON file (used by the app)")
    p_config.set_defaults(func=cmd_config)

    p_reflection = sub.add_parser("reflection", help="print a random reflection paragraph")
    p_reflection.set_defaults(func=cmd_reflection)

    p_version = sub.add_parser("version", help="print version")
    p_version.set_defaults(func=cmd_version)

    return parser


def main(argv: Optional[list[str]] = None) -> None:
    _setup_logging()
    parser = build_parser()
    args = parser.parse_args(argv)

    if getattr(args, "version", False):
        cmd_version(args)
        return
    if not getattr(args, "command", None):
        parser.print_help()
        return

    try:
        args.func(args)
    except PermissionError as exc:
        _die(str(exc))
    except KeyboardInterrupt:
        print("\nInterrupted.")
        raise SystemExit(130)


if __name__ == "__main__":
    main()
