"""focus — a scheduled, friction-based social media blocker for macOS.

Edits the system hosts file to block distracting sites. A launchd daemon
enforces a work-hours schedule and honours manual overrides (including
*temporary* off, which auto-reverts to the schedule when it expires).
"""

__version__ = "1.0.0"
__all__ = ["__version__"]
