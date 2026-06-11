# focus

A scheduled, friction-based social media blocker for macOS.

`focus` edits your system hosts file to sinkhole distracting sites, and a
launchd daemon keeps reality in sync with what you want:

- **Scheduled** — sites are blocked during work hours automatically (default
  **09:00–18:00**, every day; fully configurable).
- **Temporary off** — `focus off --for 30m` opens things up for a set time and
  then *auto-reverts to the schedule*. No "I'll turn it back on later" required.
- **Friction on demand** — a plain `focus off` makes you type out a reflection
  paragraph (with paste/auto-type detection) before it unblocks.

It's a from-scratch, production-grade rewrite of a single-file hosts hack:
a real package, a reconciling daemon, a config file, and a test suite.

---

## How it works

One function, `reconcile()`, is the source of truth. Every 60 seconds (and on
every command) it computes whether sites *should* be blocked and makes the
hosts file match:

```
effective state =
    manual override, if one is set and not expired   (focus on / focus off)
    otherwise → the schedule                          (work hours?)
```

Because a root launchd daemon runs `reconcile()` on a timer, both the schedule
and the expiry of a temporary override are enforced even if your terminal is
closed.

```
 focus on/off ─┐
               ├─► state.json ─┐
   config.json ┘               ├─► reconcile() ─► /etc/hosts ─► flush DNS
 launchd timer ────────────────┘
```

## Install

Requires macOS and Python 3.9+.

```bash
git clone git@github.com:duc-ph/focus.git
cd focus
./install.sh          # installs the `focus` CLI + the launchd daemon
```

Or step by step:

```bash
python3 -m pip install .
sudo focus install    # writes /Library/LaunchDaemons/com.ducpham.focus.daemon.plist
```

`focus install` needs `sudo` because the daemon edits `/etc/hosts`.

### Spotlight buttons (optional)

```bash
./apps/build_apps.sh  # creates "Focus On" / "Focus Off" apps in ~/Applications
```

Then trigger them from Spotlight (⌘-Space → "Focus On").

## Usage

```bash
focus status              # what's blocked, the active override, the schedule
focus on                  # block right now (override the schedule)
focus on --for 2h         # block for 2 hours, then follow the schedule again
focus off                 # unblock — requires the reflection typing challenge
focus off --for 30m       # TEMPORARY off: unblock for 30 min, then auto re-block
focus off --force         # unblock, skipping the challenge
focus auto                # clear any override and just follow the schedule
```

Durations accept `s`, `m`, `h`, `d` and combinations: `45s`, `30m`, `2h`,
`1h30m`. A bare number means minutes (`focus off --for 45`).

Example `focus status`:

```
  Status:    BLOCKED
  Override:  OFF — temporarily open (reverts in 24m)
  Schedule:  09:00–18:00, every day
  Wants:     open now (override:off)
  Sites:     26 blocked
```

## Configuration

```bash
focus config              # print the effective config
focus config --path       # print the config file location
sudo $EDITOR "$(focus config --path)"
```

Config lives at `/usr/local/etc/focus/config.json`:

```json
{
  "blocklist": ["x.com", "www.x.com", "reddit.com", "..."],
  "schedule": {
    "work_start": "09:00",
    "work_end": "18:00",
    "days": [0, 1, 2, 3, 4, 5, 6]
  },
  "reflection": {
    "enabled": true,
    "min_char_interval_ms": 25,
    "rapid_threshold": 3,
    "max_chunk_bytes": 4
  }
}
```

- **schedule.days** uses `0 = Monday … 6 = Sunday`. For weekdays only, use
  `[0, 1, 2, 3, 4]`. Overnight windows (e.g. `22:00`–`06:00`) are supported.
- **reflection.enabled = false** turns off the typing challenge.

Changes are picked up on the next daemon tick (≤ 60s) or any `focus` command.

## Commands

| Command | What it does |
| --- | --- |
| `focus on [--for DUR]` | Force-block now, optionally for a duration |
| `focus off [--for DUR] [--force]` | Unblock (challenge unless `--force`); `--for` = temporary |
| `focus auto` | Clear the override; follow the schedule |
| `focus status` | Show current state, override, schedule |
| `focus install [--interval N]` | Install/refresh the launchd daemon |
| `focus uninstall` | Remove the daemon and unblock everything |
| `focus daemon [--interval N]` | Run the reconcile loop in the foreground |
| `focus tick` | One reconcile pass (used by launchd) |
| `focus config [--path|--init]` | Show / locate / initialise config |

## Files

| Path | Purpose |
| --- | --- |
| `/usr/local/etc/focus/config.json` | Blocklist, schedule, reflection settings |
| `/usr/local/var/focus/state.json` | Active override + expiry |
| `/usr/local/var/focus/*.log` | Daemon logs |
| `/Library/LaunchDaemons/com.ducpham.focus.daemon.plist` | The schedule daemon |
| `/etc/hosts` | Where the block is applied (between focus markers) |

## Development

```bash
make dev      # venv + editable install with dev deps
make test     # pytest
make lint     # ruff
```

Tests run entirely against temp files — no root, no touching `/etc/hosts`.

## Uninstall

```bash
./uninstall.sh          # or: sudo focus uninstall && pip uninstall focus-blocker
```

This removes the daemon, strips the focus block from `/etc/hosts`, and unblocks
everything.

## License

MIT — see [LICENSE](LICENSE).
