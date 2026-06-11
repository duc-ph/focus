"""Anti-bypass typing challenge for ``focus off``.

Forces the user to type a randomly chosen reflection paragraph character by
character before unblocking. Three independent layers defeat copy/paste:

1. chunk size — a real keystroke is at most a few bytes; a paste arrives big.
2. decoded length — one keystroke decodes to one character.
3. timing — sustained sub-25ms-per-char input is not human.

The terminal is put in raw mode so we see every keystroke unbuffered. macOS /
Linux only (uses termios); callers should gate on a TTY being present.
"""

from __future__ import annotations

import os
import random
import sys
import time

from .config import Reflection
from .reflections import REFLECTION_PARAGRAPHS


class ReflectionCancelled(Exception):
    """Raised when the user aborts the challenge (Ctrl+C)."""


def run_typing_challenge(reflection: Reflection, paragraph: str | None = None) -> None:
    """Block until the user has typed the paragraph exactly. Raises
    :class:`ReflectionCancelled` if they abort."""
    import select
    import termios
    import tty

    paragraph = paragraph or random.choice(REFLECTION_PARAGRAPHS)
    fd = sys.stdin.fileno()
    old_settings = termios.tcgetattr(fd)

    pos = 0
    byte_buf = bytearray()
    last_char_time = 0.0
    rapid_count = 0

    def print_prompt() -> None:
        print("\n" + "=" * 64)
        print("Before unblocking, type the following paragraph exactly:")
        print("=" * 64 + "\n")
        print(paragraph + "\n")
        print("=" * 64)
        print("Start typing (backspace to correct, Ctrl+C to cancel):\n")

    def reset_paste(msg: str = "Pasting detected. Progress reset. Type it out.") -> None:
        nonlocal pos, rapid_count, last_char_time
        pos = 0
        rapid_count = 0
        byte_buf.clear()
        termios.tcsetattr(fd, termios.TCSADRAIN, old_settings)
        print(f"\n[{msg}]")
        # Drain buffered paste input while briefly raw.
        tty.setraw(fd)
        time.sleep(0.3)
        while select.select([fd], [], [], 0.1)[0]:
            os.read(fd, 4096)
        termios.tcsetattr(fd, termios.TCSADRAIN, old_settings)
        print_prompt()
        last_char_time = time.monotonic()
        tty.setraw(fd)

    print_prompt()
    try:
        tty.setraw(fd)
        while pos < len(paragraph):
            data = os.read(fd, 4096)
            if b"\x03" in data:  # Ctrl+C
                raise KeyboardInterrupt

            # Layer 1: chunk size.
            if len(data) > reflection.max_chunk_bytes:
                reset_paste()
                continue

            byte_buf.extend(data)
            try:
                text = byte_buf.decode("utf-8")
                byte_buf.clear()
            except UnicodeDecodeError:
                if len(byte_buf) < 4:
                    continue  # incomplete multibyte char; wait for more
                byte_buf.clear()
                continue

            # Layer 2: decoded length.
            if len(text) > 1:
                reset_paste()
                continue

            ch = text
            now = time.monotonic()
            elapsed_ms = (now - last_char_time) * 1000
            last_char_time = now

            # Layer 3: timing (ignore for backspace).
            if ch not in ("\x7f", "\x08"):
                if elapsed_ms < reflection.min_char_interval_ms:
                    rapid_count += 1
                    if rapid_count >= reflection.rapid_threshold:
                        reset_paste("Typing too fast — paste detected. Progress reset.")
                        continue
                else:
                    rapid_count = 0

            if ch in ("\x7f", "\x08"):  # backspace / delete
                if pos > 0:
                    pos -= 1
                    sys.stdout.write("\b \b")
                    sys.stdout.flush()
                continue

            if ch == paragraph[pos]:  # accept only the correct next char
                pos += 1
                sys.stdout.write(ch)
                sys.stdout.flush()
    except KeyboardInterrupt:
        termios.tcsetattr(fd, termios.TCSADRAIN, old_settings)
        raise ReflectionCancelled from None
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old_settings)

    print("\n\n✓ Reflection complete.\n")
