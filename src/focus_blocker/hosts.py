"""Read and modify the system hosts file to (un)block sites."""

from __future__ import annotations

import platform
from pathlib import Path
from typing import List, Optional

from .fsutil import atomic_write

BLOCK_START = "# === FOCUS BLOCKER START ==="
BLOCK_END = "# === FOCUS BLOCKER END ==="
# Sentinel addresses; both v4 and v6 so blocking holds on dual-stack networks.
SINKHOLES = ("127.0.0.1", "::1")


def default_hosts_path() -> Path:
    if platform.system().lower() == "windows":
        return Path(r"C:\Windows\System32\drivers\etc\hosts")
    return Path("/etc/hosts")


class HostsManager:
    """Encapsulates the marker-delimited block in the hosts file."""

    def __init__(self, blocklist: List[str], path: Optional[Path] = None) -> None:
        self.blocklist = list(dict.fromkeys(blocklist))  # de-dupe, keep order
        self.path = path or default_hosts_path()

    # ---- low-level IO ------------------------------------------------------
    def _read(self) -> str:
        try:
            return self.path.read_text(encoding="utf-8")
        except FileNotFoundError:
            return ""
        except PermissionError as exc:
            raise PermissionError(
                f"permission denied reading {self.path}; run with sudo"
            ) from exc

    def _write(self, content: str) -> None:
        try:
            atomic_write(self.path, content, mode=0o644)
        except PermissionError as exc:
            raise PermissionError(
                f"permission denied writing {self.path}; run with sudo"
            ) from exc

    # ---- block management --------------------------------------------------
    @staticmethod
    def _strip_block(content: str) -> str:
        lines = content.splitlines()
        out: List[str] = []
        inside = False
        for line in lines:
            if BLOCK_START in line:
                inside = True
                continue
            if BLOCK_END in line:
                inside = False
                continue
            if not inside:
                out.append(line)
        # Collapse trailing blank lines for tidiness, keep one newline at EOF.
        text = "\n".join(out).rstrip("\n")
        return text + "\n" if text else ""

    def _render_block(self) -> str:
        lines = [BLOCK_START, "# Managed by focus — do not edit by hand."]
        for site in self.blocklist:
            # Defense in depth: config validation already rejects hostnames
            # with whitespace, but never emit a token that could inject extra
            # /etc/hosts lines/aliases if a bad entry reaches here.
            token = str(site).split()[0] if str(site).split() else ""
            if not token:
                continue
            for sink in SINKHOLES:
                lines.append(f"{sink}\t{token}")
        lines.append(BLOCK_END)
        return "\n".join(lines)

    def is_blocked(self) -> bool:
        return BLOCK_START in self._read()

    def _current_block(self, content: str) -> str | None:
        """Return the existing focus block (markers included), or None."""
        start = content.find(BLOCK_START)
        if start == -1:
            return None
        end = content.find(BLOCK_END, start)
        if end == -1:
            return None
        return content[start:end + len(BLOCK_END)]

    def matches(self) -> bool:
        """True if a block exists *and* lists exactly the current sites.

        Lets the daemon notice blocklist edits and re-apply them even while
        already blocked, instead of waiting for the next schedule transition.
        """
        current = self._current_block(self._read())
        return current is not None and current == self._render_block()

    def block(self) -> None:
        base = self._strip_block(self._read())
        if base and not base.endswith("\n"):
            base += "\n"
        self._write(base + self._render_block() + "\n")

    def unblock(self) -> None:
        self._write(self._strip_block(self._read()))
