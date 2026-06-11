"""Command-line interface for focus."""

from __future__ import annotations

import argparse
import logging
import os
import sys
from datetime import datetime
from typing import NoReturn, Optional

from . import __version__
from .config import Config, ConfigError
from .daemon import decide, reconcile, run_foreground, tick
from .duration import DurationError, humanize, parse_duration
from .hosts import HostsManager
from .paths import config_file, ensure_dirs, log_file, state_file
from .reflection import ReflectionCancelled, run_typing_challenge
from .state import OFF, ON, State

# Set when we re-exec under sudo so the reflection challenge isn't repeated.
_REFLECTION_DONE_ENV = "FOCUS_REFLECTION_DONE"


# --------------------------------------------------------------------------
# helpers
# --------------------------------------------------------------------------
def _die(message: str, code: int = 1) -> NoReturn:
    print(f"focus: error: {message}", file=sys.stderr)
    raise SystemExit(code)


def _is_root() -> bool:
    return os.geteuid() == 0


def _reexec_root() -> None:
    """Re-run the current command under sudo. Does not return on success."""
    if _is_root():
        return
    os.environ[_REFLECTION_DONE_ENV] = "1"
    try:
        os.execvp("sudo", ["sudo", "-E", sys.executable, "-m", "focus_blocker", *sys.argv[1:]])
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
    """Set an override (root), apply immediately, and print status."""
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
    _print_status()


# --------------------------------------------------------------------------
# command handlers
# --------------------------------------------------------------------------
def cmd_on(args: argparse.Namespace) -> None:
    if not _is_root():
        _reexec_root()
    _apply_override(ON, args.for_)


def cmd_off(args: argparse.Namespace) -> None:
    config = _load_config()
    challenge_done = os.environ.get(_REFLECTION_DONE_ENV) == "1"

    if not _is_root():
        if config.reflection.enabled and not args.force and not challenge_done:
            if not sys.stdin.isatty():
                _die("`focus off` needs confirmation; run it in a terminal or pass --force")
            try:
                run_typing_challenge(config.reflection)
            except ReflectionCancelled:
                print("\nCancelled. Sites remain as they were.")
                raise SystemExit(0)
        _reexec_root()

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
    print("Override cleared — following the schedule.")
    _print_status()


def cmd_status(args: argparse.Namespace) -> None:
    _print_status()


def cmd_tick(args: argparse.Namespace) -> None:
    # Invoked by launchd as root. If a user runs it directly, escalate.
    if not _is_root():
        _reexec_root()
    result = tick()
    if args.verbose:
        print(f"reason={result.reason} desired={result.applied} changed={result.changed}")


def cmd_daemon(args: argparse.Namespace) -> None:
    if not _is_root():
        _reexec_root()
    run_foreground(interval=args.interval)


def cmd_install(args: argparse.Namespace) -> None:
    from . import service

    if not _is_root():
        _reexec_root()
    ensure_dirs()
    # Seed a config file on first install so it's easy to edit.
    if not config_file().exists():
        Config.default().save()
    plist = service.install(interval=args.interval)
    print(f"✓ Installed launchd daemon -> {plist}")
    print(f"  Config: {config_file()}")
    print(f"  State:  {state_file()}")
    _print_status()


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


def cmd_config(args: argparse.Namespace) -> None:
    path = config_file()
    if args.path:
        print(path)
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
    print(f"# {path}{'' if path.exists() else '  (not present — showing defaults)'}")
    print(json.dumps(config.to_dict(), indent=2))


def cmd_version(args: argparse.Namespace) -> None:
    print(f"focus {__version__}")


# --------------------------------------------------------------------------
# status rendering
# --------------------------------------------------------------------------
def _print_status() -> None:
    now = datetime.now()
    config = _load_config()
    state = State.load()
    hosts = HostsManager(config.blocklist)

    try:
        blocked = hosts.is_blocked()
    except PermissionError:
        blocked = None

    desired, reason = decide(config, state, now)
    mode = state.effective_mode(now)
    remaining = state.remaining(now)

    print()
    status_word = "unknown" if blocked is None else ("BLOCKED" if blocked else "open")
    print(f"  Status:    {status_word}")
    if mode == ON:
        suffix = f" (expires in {humanize(remaining)})" if remaining else " (until changed)"
        print(f"  Override:  ON — force blocked{suffix}")
    elif mode == OFF:
        suffix = f" (reverts in {humanize(remaining)})" if remaining else " (until changed)"
        print(f"  Override:  OFF — temporarily open{suffix}" if remaining
              else f"  Override:  OFF — open{suffix}")
    else:
        print("  Override:  none (following schedule)")

    sched = config.schedule
    print(f"  Schedule:  {sched.work_start}–{sched.work_end}, {sched.describe_days()}")
    print(f"  Wants:     {'blocked' if desired else 'open'} now ({reason})")
    print(f"  Sites:     {len(config.blocklist)} blocked")
    print()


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
    p_off.add_argument("--force", action="store_true",
                       help="skip the reflection typing challenge")
    p_off.set_defaults(func=cmd_off)

    p_auto = sub.add_parser("auto", help="clear override and follow the schedule")
    p_auto.set_defaults(func=cmd_auto)

    p_status = sub.add_parser("status", help="show current state and schedule")
    p_status.set_defaults(func=cmd_status)

    p_install = sub.add_parser("install", help="install the launchd schedule daemon")
    p_install.add_argument("--interval", type=int, default=60,
                           help="reconcile interval in seconds (default 60)")
    p_install.set_defaults(func=cmd_install)

    p_uninstall = sub.add_parser("uninstall", help="remove the daemon and unblock")
    p_uninstall.set_defaults(func=cmd_uninstall)

    p_daemon = sub.add_parser("daemon", help="run the reconcile loop in the foreground")
    p_daemon.add_argument("--interval", type=int, default=60)
    p_daemon.set_defaults(func=cmd_daemon)

    p_tick = sub.add_parser("tick", help="run one reconcile pass (used by launchd)")
    p_tick.add_argument("-v", "--verbose", action="store_true")
    p_tick.set_defaults(func=cmd_tick)

    p_config = sub.add_parser("config", help="show or initialise configuration")
    p_config.add_argument("--path", action="store_true", help="print the config file path")
    p_config.add_argument("--init", action="store_true", help="write the default config file")
    p_config.set_defaults(func=cmd_config)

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
