"""Install/uninstall the launchd daemon that enforces the schedule.

The daemon runs as root (it edits /etc/hosts) and fires ``focus tick`` every
60 seconds via ``StartInterval``, plus once at load. We generate the plist
dynamically so it points at the exact interpreter + entry point that is
installed, avoiding PATH surprises when launchd runs it as root.
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path
from xml.sax.saxutils import escape

from .paths import LAUNCHD_LABEL, LAUNCHD_PLIST, ensure_dirs, log_dir

PLIST_TEMPLATE = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>{label}</string>
    <key>ProgramArguments</key>
    <array>
{program_args}
    </array>
    <key>StartInterval</key>
    <integer>{interval}</integer>
    <key>RunAtLoad</key>
    <true/>
    <key>StandardOutPath</key>
    <string>{stdout}</string>
    <key>StandardErrorPath</key>
    <string>{stderr}</string>
    <key>ProcessType</key>
    <string>Background</string>
</dict>
</plist>
"""


def _program_arguments() -> list[str]:
    """Resolve the command launchd should run for ``focus tick``.

    Prefer the installed ``focus`` console script; fall back to running the
    module with the current interpreter.
    """
    focus_bin = shutil.which("focus")
    if focus_bin:
        return [focus_bin, "tick"]
    return [sys.executable, "-m", "focus_blocker", "tick"]


def render_plist(interval: int = 60) -> str:
    args = _program_arguments()
    program_args = "\n".join(f"        <string>{escape(a)}</string>" for a in args)
    logs = log_dir()
    return PLIST_TEMPLATE.format(
        label=LAUNCHD_LABEL,
        program_args=program_args,
        interval=interval,
        stdout=escape(str(logs / "daemon.out.log")),
        stderr=escape(str(logs / "daemon.err.log")),
    )


def install(interval: int = 60, plist_path: Path | None = None) -> Path:
    plist_path = plist_path or LAUNCHD_PLIST
    ensure_dirs()
    plist_path.write_text(render_plist(interval), encoding="utf-8")
    plist_path.chmod(0o644)
    # Reload: bootout (ignore failure if not loaded) then bootstrap.
    subprocess.run(["launchctl", "bootout", "system", str(plist_path)],
                   check=False, capture_output=True)
    subprocess.run(["launchctl", "bootstrap", "system", str(plist_path)], check=True)
    return plist_path


def uninstall(plist_path: Path | None = None) -> bool:
    plist_path = plist_path or LAUNCHD_PLIST
    subprocess.run(["launchctl", "bootout", "system", str(plist_path)],
                   check=False, capture_output=True)
    if plist_path.exists():
        plist_path.unlink()
        return True
    return False


def is_installed(plist_path: Path | None = None) -> bool:
    return (plist_path or LAUNCHD_PLIST).exists()
