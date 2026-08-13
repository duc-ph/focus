# focus

A scheduled, friction-based social media blocker for macOS.

focus edits your system hosts file to sinkhole distracting sites, and a
launchd daemon keeps reality in sync with what you want. You drive it entirely
from a native menu-bar app:

- **Scheduled** — sites are blocked during work hours automatically (default
  **09:00–18:00**, weekdays only; fully configurable).
- **Temporary off** — Take a Break opens things up for a set time and then
  *auto-reverts to the schedule*. No "I'll turn it back on later" required.
- **Friction on demand** — turning off makes you type out a reflection paragraph
  (with paste/auto-type detection) before it unblocks.

The menu-bar app is the only front-end; under it sits a headless engine and a
reconciling root daemon with a config file and a test suite.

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
and the expiry of a temporary override are enforced even if the app is closed.

```
 menu-bar app ─┐
               ├─► state.json ─┐
   config.json ┘               ├─► reconcile() ─► /etc/hosts ─► flush DNS
 launchd timer ────────────────┘
```

## Install

Requires macOS and Python 3.9+.

### Homebrew

```bash
brew install duc-ph/focus/focus
sudo focus install    # install the schedule daemon (edits /etc/hosts, hence sudo)
```

(See `packaging/homebrew/README.md` for how the tap is published.)

### From source

```bash
git clone git@github.com:duc-ph/focus.git
cd focus
./install.sh          # installs the engine + the launchd daemon
```

Or step by step:

```bash
python3 -m pip install .
sudo focus install    # writes /Library/LaunchDaemons/com.ducpham.focus.daemon.plist
```

`focus install` needs `sudo` because the daemon edits `/etc/hosts`.

### Menu bar app

The Focus menu-bar app is the only front-end: it shows live state (a lock icon:
filled = blocked, open = unblocked) and gives you On / Take a Break / Turn Off /
Follow Schedule / Settings from a dropdown. It drives the root daemon and never
opens a Terminal or a browser.

```bash
packaging/menubar/build.sh            # build + install to ~/Applications, launch it
packaging/menubar/build.sh --login    # …and start it automatically at login
```

Requires the Xcode command-line tools (`xcode-select --install`) to compile.
The app is **ad-hoc signed**, so the first time you launch a copy that was
*downloaded* (rather than built locally), macOS Gatekeeper will block it —
right-click the app → **Open** → **Open** once, and it launches normally after.

Every action — On, Take a Break, Turn Off, Settings — runs entirely in the app
and applies through the standard macOS admin-password prompt. The unblock
friction (below) runs natively in a window; there is no Terminal step.

## Usage

Everything is done from the menu-bar app:

- **Turn On (block now)** — block immediately, overriding the schedule.
- **Take a Break** — temporarily unblock for 15m / 30m / 1h / 2h, then re-block.
- **Turn Off** — unblock (until you turn it back on or the schedule re-blocks).
- **Follow Schedule** — clear any override and just follow the schedule.
- **Settings** — edit hours, days, break length, and the two blocklists.

Turning off or taking a break runs the unblock gate first (see below); turning
on needs no friction.

### The unblock gate

Before any unblock, the app makes you, in order:

1. **Reflection** — type a randomly chosen paragraph exactly (unless reflection
   is disabled in Settings).
2. **State a purpose** — at least 20 characters describing what you'll actually
   do. Stops "unblock for one thing, get hooked, forget why".
3. **Confirm** — type a short line, *shown to you and different every time*,
   confirming your purpose is worth revisiting social media. It changes each
   unblock so you can't do it from muscle memory.

The typed steps accept only the correct next character, so a typo just doesn't
register — no hunting back through the text to fix it. Pasting is disabled, and
there is no bypass. Changing settings in the app also requires the reflection
step.

## Configuration

Edit settings in the menu-bar app's **Settings** window: the default break
time, the blocking schedule (hours and days), the reflection toggle, and the two
blocklists. Saving applies through the macOS admin-password prompt.

Config lives at `/usr/local/focus/etc/config.json` (root-owned):

```json
{
  "blocklist": ["x.com", "www.x.com", "reddit.com", "..."],
  "always_blocklist": ["facebook.com", "www.facebook.com"],
  "schedule": {
    "work_start": "09:00",
    "work_end": "18:00",
    "days": [0, 1, 2, 3, 4]
  },
  "break": {
    "default_duration": "30m"
  },
  "reflection": {
    "enabled": true,
    "min_char_interval_ms": 25,
    "rapid_threshold": 3,
    "max_chunk_bytes": 4
  }
}
```

- **blocklist** — blocked during the schedule window (and by `focus on`); a
  `focus off` break opens these.
- **always_blocklist** — blocked around the clock, ignoring the schedule. A
  `focus off` break still opens these (a break opens everything). Use it for
  sites you never want during work *or* off hours. Empty by default.
- **schedule.days** uses `0 = Monday … 6 = Sunday`. Weekdays only is the
  default; add `5, 6` to also block on weekends. Overnight windows
  (e.g. `22:00`–`06:00`) are supported.
- **break.default_duration** is the duration offered by default when you Take a
  Break in the menu-bar app.
- **reflection.enabled = false** turns off the typing challenge.

Changes are picked up on the next daemon tick (≤ 60s).

## Engine commands

The `focus` command is the headless engine the menu-bar app and the launchd
daemon invoke; it is not a terminal tool. It is documented here for reference —
day-to-day use is entirely through the app.

| Command | What it does |
| --- | --- |
| `focus install [--interval N]` | Install/refresh the launchd daemon (setup) |
| `focus uninstall [--purge]` | Remove the daemon and unblock; `--purge` deletes config/state/logs too |
| `focus status` | Emit current state/override/schedule as JSON (used by the app) |
| `focus on [--for DUR]` | Force-block now, optionally for a duration |
| `focus off --assume-reflected [--for DUR]` | Apply an unblock (the app calls this after its native reflection gate) |
| `focus auto` | Clear the override; follow the schedule |
| `focus config [--show\|--get KEY\|--import FILE\|--path\|--init]` | Inspect / import config (the app uses `--show` and `--import`) |
| `focus reflection` | Print a random reflection paragraph (used by the app) |
| `focus tick` | One reconcile pass (used by launchd) |
| `focus daemon [--interval N]` | Run the reconcile loop in the foreground |

## Files

| Path | Purpose |
| --- | --- |
| `/usr/local/focus/etc/config.json` | Blocklist, schedule, reflection settings |
| `/usr/local/focus/var/state.json` | Active override + expiry |
| `/usr/local/focus/var/*.log` | Daemon logs |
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
sudo focus uninstall --purge   # daemon, /etc/hosts block, config/state/logs
brew uninstall focus           # if installed via Homebrew
# or, from a source install:
./uninstall.sh                 # sudo focus uninstall && pip uninstall focus-blocker
```

(Also delete `~/Applications/Focus.app` and, if you installed the login agent,
`~/Library/LaunchAgents/com.ducpham.focus.menubar.plist`.)

Plain `focus uninstall` removes the daemon and strips the focus block from
`/etc/hosts` but keeps your config; `--purge` leaves no trace.

## Security

focus runs a root daemon that edits `/etc/hosts`. See [SECURITY.md](SECURITY.md)
for the threat model and hardening (input validation, no `sudo -E`, path
ownership checks). Report issues via a private GitHub security advisory.

## License

MIT — see [LICENSE](LICENSE).
