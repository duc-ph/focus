"""Filesystem locations used by focus.

All paths can be overridden with environment variables, which keeps the
test-suite (and CI) entirely off the real system files:

    FOCUS_CONFIG   -> config.json
    FOCUS_STATE    -> state.json
    FOCUS_LOG_DIR  -> directory for log files

Security: these overrides are **ignored when running as root** (euid 0). The
CLI escalates via sudo, and honouring attacker-settable env vars inside the
root process would let a non-root user redirect where root reads and writes
files. Root always uses the fixed /usr/local defaults.
"""

from __future__ import annotations

import os
import shutil
from pathlib import Path

# Defaults live under a dedicated /usr/local/focus tree. We deliberately do
# NOT use /usr/local/etc or /usr/local/var: on many Homebrew setups those are
# owned by the admin user and are group-writable, so assert_secure_for_root()
# (correctly) refuses to let the root daemon trust anything beneath them. The
# parent /usr/local is root:wheel 0755, so a focus-owned subtree under it can
# be created root-owned and pass the privilege-boundary check.
DEFAULT_BASE_DIR = Path("/usr/local/focus")
DEFAULT_CONFIG_DIR = DEFAULT_BASE_DIR / "etc"
DEFAULT_STATE_DIR = DEFAULT_BASE_DIR / "var"
# Root-owned snapshot of the focus_blocker package that the launchd daemon runs
# from, so root never executes code out of a user-writable install location.
DEFAULT_LIB_DIR = DEFAULT_BASE_DIR / "lib"

LAUNCHD_LABEL = "com.ducpham.focus.daemon"
LAUNCHD_PLIST = Path("/Library/LaunchDaemons") / f"{LAUNCHD_LABEL}.plist"


def _override(name: str) -> str | None:
    """Return an env path override, but never when we are root."""
    if os.geteuid() == 0:
        return None
    return os.environ.get(name)


def config_file() -> Path:
    override = _override("FOCUS_CONFIG")
    return Path(override) if override else DEFAULT_CONFIG_DIR / "config.json"


def state_file() -> Path:
    override = _override("FOCUS_STATE")
    return Path(override) if override else DEFAULT_STATE_DIR / "state.json"


def log_dir() -> Path:
    override = _override("FOCUS_LOG_DIR")
    return Path(override) if override else DEFAULT_STATE_DIR


def log_file() -> Path:
    return log_dir() / "focus.log"


def lib_dir() -> Path:
    override = _override("FOCUS_LIB_DIR")
    return Path(override) if override else DEFAULT_LIB_DIR


class InsecurePathError(RuntimeError):
    """Raised when a path root writes to is owned/writable by a non-root user."""


def assert_secure_for_root(path: Path) -> None:
    """Refuse to trust *path* (and its existing ancestors) when running as root.

    Guards the privilege boundary: a non-root user must not be able to make
    root read or write through a symlink, or into a directory they can modify.
    Every existing component must be root-owned and not group/other-writable,
    and no component may be a symlink. No-op when not root, so unit tests
    (which run unprivileged against tmp dirs) are unaffected.
    """
    if os.geteuid() != 0:
        return
    checked = path if path.exists() or path.is_symlink() else path.parent
    current = checked
    seen = set()
    while True:
        key = str(current)
        if key in seen:
            break
        seen.add(key)
        if current.is_symlink():
            raise InsecurePathError(f"refusing to use symlinked path component: {current}")
        if current.exists():
            st = current.lstat()
            if st.st_uid != 0:
                raise InsecurePathError(f"path not owned by root: {current} (uid {st.st_uid})")
            if st.st_mode & 0o022:
                raise InsecurePathError(f"path is group/other-writable: {current}")
        parent = current.parent
        if parent == current:
            break
        current = parent


def ensure_dirs() -> None:
    """Create the config/state/log directories (requires root for defaults).

    When root, each directory is verified secure (root-owned, no symlink
    components, not world/group-writable) and created 0755 root-owned so a
    non-root user can neither pre-create it as a symlink nor tamper with what
    the root daemon later trusts.
    """
    for path in {config_file().parent, state_file().parent, log_dir()}:
        assert_secure_for_root(path)
        path.mkdir(parents=True, exist_ok=True)
        if os.geteuid() == 0:
            os.chown(path, 0, 0)
            path.chmod(0o755)


def purge() -> list:
    """Delete config, state and log files; remove their dirs if now empty.

    Returns the paths that were removed. Never touches /etc/hosts — callers
    unblock via HostsManager first.
    """
    removed = []
    files = {config_file(), state_file(), log_file(),
             log_dir() / "daemon.out.log", log_dir() / "daemon.err.log",
             lib_dir() / "focus_daemon.py"}
    for path in files:
        # Never follow a symlink out of our own dirs when deleting as root.
        if path.is_symlink():
            continue
        if path.is_file():
            path.unlink()
            removed.append(path)
    # Vendored package snapshot (a whole subtree, not a single file).
    vendored = lib_dir() / "focus_blocker"
    if vendored.is_dir() and not vendored.is_symlink():
        shutil.rmtree(vendored)
        removed.append(vendored)
    for directory in {config_file().parent, state_file().parent, log_dir(), lib_dir()}:
        try:
            directory.rmdir()  # only succeeds if empty
            removed.append(directory)
        except OSError:
            pass
    return sorted(removed)
