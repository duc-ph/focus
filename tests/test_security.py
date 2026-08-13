"""Regression tests for the security hardening (audit findings C1/C2/H1/H2/L*)."""

import pathlib
import plistlib
import sys

import pytest

from focus_blocker import cli, paths, service
from focus_blocker.config import Config, ConfigError, Schedule
from focus_blocker.hosts import HostsManager
from focus_blocker.state import State


def _write_daemon_plist(path, launcher="/usr/local/focus/lib/focus_daemon.py",
                        interp="/usr/bin/python3"):
    path.write_bytes(plistlib.dumps({
        "Label": "com.ducpham.focus.daemon",
        "ProgramArguments": [interp, "-I", launcher, "tick"],
    }))
    return path


# --- C1: /etc/hosts injection via blocklist -------------------------------
@pytest.mark.parametrize("bad", [
    "x.com\n1.2.3.4\tapple.com",   # newline injection
    "evil.com 0.0.0.0 bank.com",   # whitespace aliasing
    "x.com\t9.9.9.9",              # tab
    "http://x.com",                # scheme
    "x.com/path",                  # path
    "x.com:8080",                  # port
    "",                            # empty
])
def test_blocklist_rejects_non_hostnames(bad):
    with pytest.raises(ConfigError):
        Config(blocklist=[bad]).validate()


def test_blocklist_accepts_plain_hostnames():
    Config(blocklist=["x.com", "www.facebook.com", "web.whatsapp.com"]).validate()


def test_hosts_render_never_injects_extra_lines():
    # Even if a bad entry somehow reaches the renderer, it must not add lines.
    block = HostsManager(["x.com\n1.2.3.4\tapple.com"])._render_block()
    assert "1.2.3.4" not in block
    assert "apple.com" not in block
    # One sinkhole line per SINKHOLE for the single real token.
    assert block.count("\tx.com") == 2


# --- H1: root refuses non-root-owned / symlinked paths --------------------
def test_assert_secure_for_root_rejects_non_root_owned(tmp_path, monkeypatch):
    # Pretend to be root; the tmp dir is owned by the (non-root) test user,
    # so the ownership check must reject it.
    monkeypatch.setattr(paths.os, "geteuid", lambda: 0)
    target = tmp_path / "focus" / "config.json"
    with pytest.raises(paths.InsecurePathError):
        paths.assert_secure_for_root(target)


def test_assert_secure_for_root_noop_when_not_root(tmp_path, monkeypatch):
    monkeypatch.setattr(paths.os, "geteuid", lambda: 1000)
    paths.assert_secure_for_root(tmp_path / "whatever")  # must not raise


def test_assert_secure_for_root_rejects_symlink(tmp_path, monkeypatch):
    monkeypatch.setattr(paths.os, "geteuid", lambda: 0)
    link = tmp_path / "link"
    link.symlink_to(tmp_path)
    with pytest.raises(paths.InsecurePathError):
        paths.assert_secure_for_root(link)


# --- H2: FOCUS_* env overrides ignored when root --------------------------
def test_env_overrides_ignored_as_root(tmp_path, monkeypatch):
    monkeypatch.setenv("FOCUS_CONFIG", str(tmp_path / "evil.json"))
    monkeypatch.setenv("FOCUS_STATE", str(tmp_path / "evil-state.json"))
    monkeypatch.setattr(paths.os, "geteuid", lambda: 0)
    assert paths.config_file() == paths.DEFAULT_CONFIG_DIR / "config.json"
    assert paths.state_file() == paths.DEFAULT_STATE_DIR / "state.json"


def test_env_overrides_honoured_when_not_root(tmp_path, monkeypatch):
    monkeypatch.setenv("FOCUS_CONFIG", str(tmp_path / "cfg.json"))
    monkeypatch.setattr(paths.os, "geteuid", lambda: 1000)
    assert paths.config_file() == tmp_path / "cfg.json"


# --- C2: daemon program path must not be world-writable/symlinked ----------
def test_program_path_rejects_world_writable(tmp_path):
    py = tmp_path / "python"
    py.write_text("#!/bin/sh\n")
    py.chmod(0o777)  # world-writable
    with pytest.raises(service.InsecureProgramError):
        service._assert_safe_program_path(py)


def test_program_path_accepts_normal_binary(tmp_path):
    py = tmp_path / "python"
    py.write_text("#!/bin/sh\n")
    py.chmod(0o755)
    service._assert_safe_program_path(py)  # must not raise


# --- C2b: root must refuse a user-writable interpreter/package -------------
# Regression for the privilege-escalation where launchd (root) ran a Python /
# focus_blocker package living in a user-writable install location (brew in
# /opt/homebrew, pip/venv/miniforge in $HOME, an app bundle in ~/Applications).
# Any code running as the installing user, with no password, could overwrite
# it and be executed as root on the next tick.
def test_program_path_rejects_non_root_owned_when_root(tmp_path, monkeypatch):
    # A perfectly ordinary 0755 interpreter owned by the (non-root) user — the
    # exact miniforge/venv case — must be REJECTED once we are root, even
    # though it is neither world-writable nor a symlink.
    monkeypatch.setattr(service.os, "geteuid", lambda: 0)
    py = tmp_path / "python"
    py.write_text("#!/bin/sh\n")
    py.chmod(0o755)
    with pytest.raises(service.InsecureProgramError):
        service._assert_safe_program_path(py)


def test_choose_interpreter_prefers_current_when_safe(monkeypatch):
    # Non-root: the current interpreter is accepted (ownership isn't enforced).
    monkeypatch.setattr(service.os, "geteuid", lambda: 1000)
    assert service._choose_interpreter() == pathlib.Path(sys.executable).resolve()


def test_choose_interpreter_refuses_when_no_safe_interpreter(tmp_path, monkeypatch):
    # As root with a user-owned interpreter and no root-owned fallback, install
    # must fail loudly rather than bake a user-writable path into a root plist.
    monkeypatch.setattr(service.os, "geteuid", lambda: 0)
    fake_py = tmp_path / "python"
    fake_py.write_text("#!/bin/sh\n")
    fake_py.chmod(0o755)
    monkeypatch.setattr(service.sys, "executable", str(fake_py))
    monkeypatch.setattr(service, "SYSTEM_INTERPRETERS", ())
    with pytest.raises(service.InsecureProgramError):
        service._choose_interpreter()


def test_vendor_package_snapshots_root_owned_copy(tmp_path, monkeypatch):
    # The daemon must run from a vendored snapshot, not the user's install.
    monkeypatch.setenv("FOCUS_LIB_DIR", str(tmp_path / "lib"))
    launcher = service._vendor_package()
    lib = pathlib.Path(str(tmp_path / "lib"))
    assert launcher == lib / "focus_daemon.py"
    assert launcher.is_file()
    # The whole package is copied (so root imports a self-contained snapshot).
    assert (lib / "focus_blocker" / "service.py").is_file()
    assert (lib / "focus_blocker" / "cli.py").is_file()
    # __pycache__ is excluded from the snapshot.
    assert not (lib / "focus_blocker" / "__pycache__").exists()
    # Nothing in the snapshot is group/other-writable.
    for path in [launcher, *lib.rglob("*")]:
        if path.is_symlink():
            continue
        assert not (path.stat().st_mode & 0o022), path


def test_render_plist_runs_isolated_vendored_launcher(monkeypatch, tmp_path):
    monkeypatch.setenv("FOCUS_LIB_DIR", str(tmp_path / "lib"))
    monkeypatch.setattr(service.os, "geteuid", lambda: 1000)
    plist = service.render_plist(interval=60)
    # Isolated mode + the vendored launcher, never `-m focus_blocker` from the
    # user's (writable) install location.
    assert "<string>-I</string>" in plist
    assert str(tmp_path / "lib" / "focus_daemon.py") in plist
    assert "-m" not in plist


# --- L2: corrupt state must not crash a reconcile tick --------------------
def test_state_load_tolerates_corrupt_timestamp(tmp_path):
    path = tmp_path / "state.json"
    path.write_text('{"override": {"mode": "off", "expires_at": "not-a-date"}}')
    st = State.load(path)          # must not raise
    assert st.mode is None         # falls back to no override


def test_state_load_ignores_unknown_mode(tmp_path):
    path = tmp_path / "state.json"
    path.write_text('{"override": {"mode": "banana"}}')
    assert State.load(path).mode is None


# --- H3: privileged re-exec runs the vendored root-owned copy, not user code -
# The daemon vendoring is undone if `focus on/off/...` re-escalate through the
# user-writable interpreter+package. Privileged commands must re-exec through
# the validated root-owned command recorded in the (root-only) daemon plist.
def test_installed_root_command_parses_trusted_plist(tmp_path, monkeypatch):
    plist = _write_daemon_plist(tmp_path / "daemon.plist")
    # Pretend the file is root-owned & not other-writable (it isn't in a test).
    monkeypatch.setattr(service, "_plist_is_trusted", lambda p: True)
    assert service.installed_root_command(plist) == [
        "/usr/bin/python3", "-I", "/usr/local/focus/lib/focus_daemon.py",
    ]


def test_installed_root_command_untrusted_when_not_root_owned(tmp_path):
    # A plist we (a non-root test user) own must NOT be trusted as a root command.
    plist = _write_daemon_plist(tmp_path / "daemon.plist")
    assert service.installed_root_command(plist) is None


def test_installed_root_command_rejects_wrong_launcher(tmp_path, monkeypatch):
    plist = _write_daemon_plist(tmp_path / "daemon.plist", launcher="/tmp/evil.py")
    monkeypatch.setattr(service, "_plist_is_trusted", lambda p: True)
    assert service.installed_root_command(plist) is None


def test_plist_is_trusted_rejects_symlink(tmp_path):
    real = _write_daemon_plist(tmp_path / "daemon.plist")
    link = tmp_path / "link.plist"
    link.symlink_to(real)
    assert service._plist_is_trusted(link) is False


def test_root_argv_uses_vendored_command_when_installed(monkeypatch):
    monkeypatch.setattr(service, "installed_root_command",
                        lambda: ["/usr/bin/python3", "-I",
                                 "/usr/local/focus/lib/focus_daemon.py"])
    monkeypatch.setattr(cli.sys, "argv", ["focus", "off", "--for", "30m"])
    argv = cli._root_argv(["--assume-reflected"], bootstrap=False)
    assert argv == [
        cli._SUDO, "/usr/bin/python3", "-I",
        "/usr/local/focus/lib/focus_daemon.py",
        "off", "--for", "30m", "--assume-reflected",
    ]
    # Never the user-writable interpreter/module.
    assert "-m" not in argv
    assert sys.executable not in argv


def test_root_argv_bootstrap_runs_current_interpreter(monkeypatch):
    # install (bootstrap) must run the current code so it can vendor it, even
    # when a daemon plist already exists.
    monkeypatch.setattr(service, "installed_root_command",
                        lambda: ["/usr/bin/python3", "-I", "/x/focus_daemon.py"])
    monkeypatch.setattr(cli.sys, "argv", ["focus", "install"])
    argv = cli._root_argv(None, bootstrap=True)
    assert argv == [cli._SUDO, sys.executable, "-m", "focus_blocker", "install"]


def test_root_argv_auto_bootstraps_when_not_installed(monkeypatch):
    monkeypatch.setattr(service, "installed_root_command", lambda: None)
    monkeypatch.setattr(cli.sys, "argv", ["focus", "on"])
    argv = cli._root_argv(None, bootstrap=False)
    assert argv == [cli._SUDO, sys.executable, "-m", "focus_blocker", "on"]


def test_root_argv_bootstrap_refuses_world_writable_interpreter(tmp_path, monkeypatch):
    evil = tmp_path / "python"
    evil.write_text("#!/bin/sh\n")
    evil.chmod(0o777)  # world-writable interpreter
    monkeypatch.setattr(service, "installed_root_command", lambda: None)
    monkeypatch.setattr(cli.sys, "executable", str(evil))
    monkeypatch.setattr(cli.sys, "argv", ["focus", "on"])
    with pytest.raises(SystemExit):
        cli._root_argv(None, bootstrap=False)


# --- L1: malformed config must not raise uncaught TypeError ----------------
def test_config_ignores_unknown_keys(tmp_path):
    path = tmp_path / "config.json"
    path.write_text('{"schedule": {"work_end": "17:00", "bogus": 1}, "surprise": true}')
    cfg = Config.load(path)
    assert cfg.schedule.work_end == "17:00"


def test_config_non_int_days_rejected():
    with pytest.raises(ConfigError):
        Config(schedule=Schedule(days=["monday"])).validate()
