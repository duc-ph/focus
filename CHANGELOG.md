# Changelog

All notable changes to this project are documented here.
The format is based on [Keep a Changelog](https://keepachangelog.com/).

## [2.0.0] — 2026-11-23

Focus is now a single self-contained Mac app, shipped as a `.dmg`. No Python,
no Homebrew, no Terminal.

### Changed
- **Rewritten in Swift.** The engine is a Swift library (`FocusCore`) with a
  small root helper (`focus-helper`); the menu-bar app uses the library
  directly instead of running a `focus` command. Settings and state files keep
  the same format, so an existing install carries over.
- **Install is a button.** On first run the app shows a setup window; clicking
  Install (and entering the Mac password) copies the helper to
  `/Library/focus/bin` and replaces the old Python daemon. A newer app offers
  **Update…** the same way.
- **Blocking from the first minute.** A new install blocks the feeds around the
  clock, and Messenger, YouTube, WhatsApp and Telegram during work hours.
- **One name per site.** Settings lists `messenger.com` once; Focus blocks the
  `www.` address with it, plus known extra addresses of popular sites (such as
  `m.facebook.com`, `old.reddit.com`, `web.whatsapp.com`). A pasted web address
  is reduced to its site name. Older lists with both forms show as one line.
- **Nothing happens before Install.** Until setup is done there is no menu-bar
  icon and no login item; closing the setup window quits Focus.
- **A menu that fits the moment.** It lists only actions that would change
  something: Take a Break and Turn Off Blocking… while blocking, End Break Now
  during a break (with the time left next to the lock), Turn Blocking Back On
  when off. "Follow Schedule" and "Refresh" are gone.
- **Save in Settings** is enabled only once something has changed, and the
  window has a tidier layout.
- **The reflection step is always on.** The switch that turned it off is gone
  from Settings, and a saved "off" from an earlier version is ignored.
- **Replacing the app without quitting it first** now works: opening the new
  copy closes the old one that was still in memory and takes over.
- **Starts at login by itself.** The app keeps its own login item up to date.
- **Quit asks first** and explains that blocking stays active. Opening Focus
  while it is running now shows the Settings window.
- **Uninstall…** in the menu removes everything after the full typing
  challenge and the password prompt.
- **Settings changes that block less** (removing a site, changing the hours or
  days) now need the full challenge, not only the
  reflection step.
- **Follow Schedule** needs the full challenge when it would unblock sites
  right now (a manual Turn On outside work hours).
- The menu says **"Blocked (turned on manually)"** / **"Open (turned off
  manually)"** instead of "(following schedule)" when you switched it by hand.
- **Upgrading from the old Focus** is spelled out: the setup window says it is
  an upgrade that keeps your settings, and opening the new app while the old
  one is still running tells you to quit the old one first.
- The unused **Break length** box is gone from Settings (breaks come from the
  Take a Break… menu).
- Uninstall cleans `/etc/hosts` *before* removing the daemon, so a failure can
  no longer leave sites blocked with nothing installed.
- Hardening: saved settings are tied to the password prompt by a SHA-256
  digest, helper commands take turns through a lock file, the password prompt
  runs with a minimal environment, and the app and helper are signed with the
  hardened runtime.
- `scripts/build-dmg.sh` builds a universal (Apple silicon + Intel), ad-hoc
  signed `dist/Focus-<version>.dmg` and prints its SHA-256.

### Fixed
- A damaged block in `/etc/hosts` (start marker without an end marker) no
  longer makes Focus delete the lines below it; only its own entries go.
- Installing over a running daemon retries while the old one finishes
  unloading instead of failing.

### Removed
- The Python engine, `pip` package, `install.sh` / `uninstall.sh`, the
  Makefile and `app/build.sh`.

## [1.1.0] — never released (last Python version)

### Changed
- **Repo cleanup.** The menu-bar app moved from `packaging/menubar/` to `app/`.
  `./install.sh` now does the whole install (engine, root daemon, app) and
  `./uninstall.sh` the whole removal. `app/build.sh` installs to
  `/Applications` and always registers the login agent (the `--login` flag is
  gone), so the icon comes back after a reboot.
- Removed the unpublished Homebrew formula, the reference launchd template, and
  engine commands nothing called (`daemon`, `version`, `config --get/--path/
  --init`, `status --json`, `tick -v`).

### Removed
- **The terminal-facing CLI surface.** The Focus menu-bar app is now the only
  front-end, so the redundant human-facing pieces are gone: the `focus config`
  web settings server (`settings_ui.py`), the Spotlight "Focus On/Off/Break/
  Config" Terminal launcher apps (`focus apps`, `apps.py`), the interactive
  terminal reflection typing-challenge (`reflection.py`), and the pretty
  `focus status` text output. This also drops the whole local-HTTP-server and
  AppleScript-app-generation attack surface. What remains is a headless engine
  invoked by the app and the launchd daemon: `on`, `off --assume-reflected`,
  `auto`, `status` (JSON), `config --show/--get/--import/--init/--path`,
  `reflection`, `install`, `uninstall`, `tick`, `daemon`. `focus off` with no
  `--assume-reflected` is refused and points at the app (the app runs the
  reflection challenge natively).

### Security
- **Privileged actions now escalate through root-owned code only.** Previously
  `focus on`/`off`/`auto`/`uninstall` re-exec'd `sudo <your python> -m
  focus_blocker`, and the menu-bar app ran the resolved `focus` binary as root
  via the admin prompt — both executing code from a user-writable install
  (`/opt/homebrew`, `~/miniforge3`, a venv in `$HOME`), which undid the daemon's
  vendoring: a non-root process could overwrite that code and inherit root the
  next time you authenticated. Privileged commands now re-exec the validated
  root-owned command recorded in the daemon's LaunchDaemon plist (a root-owned
  interpreter running the vendored launcher in isolated mode), and the menu-bar
  app runs that same command and refuses to run a user-writable `focus` as root.
  `focus install` remains the single bootstrap that runs the current code as
  root (to vendor it); it rejects a world-writable interpreter. See SECURITY.md.
- **Settings page hardened:** the local `focus config` server validates the
  `Host` header (DNS-rebinding defense) and sends `Cache-Control: no-store`,
  `Referrer-Policy: no-referrer`, and `X-Content-Type-Options: nosniff`.
- **No user-writable fallback to root, ever.** The CLI and the menu-bar app now
  refuse to escalate any command other than `install` unless the vendored root
  daemon already exists — previously both would fall back to running the
  resolved/current `focus` (even a root-owned console-script that imports its
  package from a user-writable location) as root, which could re-open the
  privilege escalation. If the daemon isn't installed they tell you to run
  `sudo focus install` first.
- **State moved to `/Library/focus`** (was `/usr/local/focus`). `/Library` is
  root-owned on every supported macOS; `/usr/local` is handed to the installing
  user by Intel Homebrew, which made `sudo focus install` fail its own
  privilege-boundary check on that whole population. Config/state directories
  are also now created under a fixed `0o022` umask so intermediate dirs can't
  inherit a group/other-writable mode.
- **`config --import` refuses a symlinked source path as root**, so it can't be
  aimed at a file outside the caller's reach for root to read.
- **Absolute paths for root-run helpers.** `launchctl`, `dscacheutil` and
  `killall` are now invoked by absolute path so `$PATH` never decides which
  binary root runs.
- **Distribution signing in `build.sh`.** Set `CODESIGN_IDENTITY` (Developer ID)
  to sign with the hardened runtime and `NOTARIZE_PROFILE` to notarize + staple;
  ad-hoc signing is now clearly local-dev-only and no longer implies the app is
  safe to hand to other Macs.

### Added
- **Purpose + acknowledgement gate before unblocking.** `focus off` (and the
  menu-bar Turn Off / Take a Break) now require, in order: (1) the reflection
  paragraph, (2) stating a concrete purpose of at least 20 characters, then
  (3) a per-unblock confirmation line that changes every time (defeats muscle
  memory). The menu-bar app runs this natively — no Terminal — and, like the
  terminal, accepts only the correct next character in the typed steps so a typo
  never has to be hunted down.
- **Settings changes require reflection** when reflection is enabled: the
  menu-bar Settings save runs the reflection challenge before writing config.
- **Native reflection, no Terminal.** The menu-bar app performs the whole
  challenge in-app and applies changes via the macOS admin prompt; paste is
  disabled during the typed challenges so they can't be shortcut. All actions
  (On / Break / Off / Follow Schedule / Settings) now use the admin prompt
  instead of opening Terminal.
- `focus reflection` prints a random reflection paragraph (used by the app so
  its native challenge shares the CLI's paragraphs).
- **Always-block list** (`always_blocklist`): sites blocked around the clock,
  ignoring the schedule. A `focus off` break still opens them (a break opens
  everything). The existing `blocklist` remains the schedule-only list. Both
  are editable in the menu-bar Settings window and the `focus config` web page.
  `focus status` now reports the counts (always-blocked vs on-schedule), and
  `status --json` gains `always_sites` / `scheduled_sites` / `active_sites`
  (replacing the old `sites` / `desired` fields).
- **Menu-bar app** (`packaging/menubar/`): a native Swift companion that shows
  live block state (lock icon) and offers On / Take a Break / Turn Off / Follow
  Schedule / Settings. Build with `packaging/menubar/build.sh` (`--login`
  installs a LaunchAgent so it starts at every login). Ad-hoc signed, and
  single-instance — a login agent plus a manual launch can't produce two
  menu-bar icons. Recommended over the Spotlight apps, which depend on
  Spotlight indexing.
- **In-app settings**: the menu-bar app edits the schedule, break length,
  reflection toggle and blocklist in a native window and saves via the macOS
  admin prompt — no Terminal or browser.
- `focus status --json` emits machine-readable status (used by the menu-bar app).
- `focus config --import FILE` validates and saves a full config from JSON
  (used by the in-app settings save).

### Security
- **Root daemon now runs a vendored, root-owned copy of the code.** Previously
  the launchd daemon ran `python -m focus_blocker` from wherever focus was
  installed. For the common installs — `~/miniforge3`, `/opt/homebrew`, a venv
  in `$HOME`, an app bundle in `~/Applications` — that interpreter and package
  are writable by the (unprivileged) installing user, so any code running as
  that user, with no password, could overwrite them and be executed as **root**
  on the next 60-second tick: a local privilege escalation. `focus install` now
  snapshots the package into root-owned `/usr/local/focus/lib` and runs it with
  a validated root-owned interpreter (`/usr/bin/python3` when the current one
  isn't root-owned) in isolated mode (`python3 -I`). Install fails loudly if no
  root-owned interpreter is available instead of trusting a user-writable one.
  `focus uninstall --purge` removes the vendored snapshot. See `SECURITY.md`.

### Changed
- Removed `focus off --force` (the reflection-skip escape hatch). Unblocking is
  now always gated by the full challenge. An internal `--assume-reflected` flag
  exists for the apply step but is honoured only when already root (after the
  challenge ran), so it is not a bypass.
- Default config/state moved from `/usr/local/etc/focus` and
  `/usr/local/var/focus` to a dedicated root-owned `/usr/local/focus` tree
  (`etc/`, `var/`). The old locations sit under directories that Homebrew makes
  user-owned and group-writable, which the root daemon's security check
  (correctly) refuses — causing `focus off`/`install` to fail with
  `InsecurePathError`. The new parent (`/usr/local`, `root:wheel 0755`) passes.

## [1.1.0] - 2026-07-05

### Added
- **Settings page**: `focus config` now opens a local web page for editing the
  default break time, the blocking schedule (hours and days) and the blocked
  sites. `focus config --show` prints the JSON as before, and
  `focus config --get KEY` prints a single value (dotted keys).
- **Focus Config** Spotlight app (built by `apps/build_apps.sh`).
- `break.default_duration` config value; the Focus Break app dialog uses it
  as its default.
- `focus apps` builds the Spotlight launcher apps from the installed package
  (no repo checkout needed) and registers them with Launch Services +
  `mdimport` so they're searchable immediately. `apps/build_apps.sh` is now a
  thin wrapper around it.
- `focus uninstall --purge` deletes config, state, logs and the Spotlight
  apps for a traceless uninstall.
- Homebrew tap formula and release instructions under `packaging/homebrew/`.

### Changed
- Default schedule days are now weekdays only (Mon–Fri); weekends are open
  unless configured otherwise.

### Security
Hardened the privilege boundary ahead of public distribution (two independent
audits). See `SECURITY.md`.
- **/etc/hosts injection (critical)**: blocklist entries are now validated as
  bare hostnames, so a config value can no longer inject extra lines/aliases
  into `/etc/hosts` when written by the root daemon. `hosts.py` also strips any
  stray whitespace defensively.
- **Root code-exec via PATH (critical)**: the launchd daemon program is no
  longer resolved through `$PATH`; it uses the absolute interpreter path and
  refuses to bake a world-writable or symlinked program path into the root
  plist.
- **sudo environment passthrough (high)**: privilege escalation no longer uses
  `sudo -E`. The re-exec runs `/usr/bin/sudo` by absolute path and passes no
  environment, so `FOCUS_CONFIG`/`FOCUS_STATE`/`FOCUS_LOG_DIR` can't redirect
  where root reads/writes (this also closed a root arbitrary-delete path via
  `uninstall --purge`). Those env overrides are additionally ignored whenever
  `euid == 0`.
- **Reflection-challenge bypass (high)**: removed the `FOCUS_REFLECTION_DONE`
  env signal that let `focus off` skip the typing challenge.
- **Path hardening (high)**: when running as root, focus verifies its
  config/state directories are root-owned, non-symlinked and not
  group/other-writable before trusting them, and creates them `root:wheel`
  0755.
- **Settings server (medium)**: bounds the POST body (rejects oversized /
  non-numeric `Content-Length`) and auto-stops after 15 minutes so a
  config-writing localhost endpoint isn't left listening.
- **Robustness**: malformed config/state JSON no longer crashes the root
  reconcile tick; unknown keys and wrong types are rejected or ignored safely.

## [1.0.0] - 2026-06-11

First production release — a full rewrite of the original single-file
`dns_blocker.py` script.

### Added
- `focus` CLI with subcommands: `on`, `off`, `auto`, `status`, `install`,
  `uninstall`, `daemon`, `tick`, `config`, `version`.
- **Temporary off**: `focus off --for 30m` unblocks now and auto-reverts to
  the schedule when it expires. Also `focus on --for 2h`.
- **Schedule enforcement** via a root launchd daemon that reconciles the hosts
  file every 60s (default work hours 09:00–18:00, configurable days/hours).
- `focus auto` to clear an override and follow the schedule.
- Reflection typing challenge preserved for `focus off`, with three-layer
  paste/auto-type detection; tunable via config.
- IPv4 + IPv6 sinkholing and automatic macOS DNS cache flush on changes.
- JSON config file with validation and safe partial-merge of defaults.
- Atomic writes for hosts/state/config; resilient daemon loop.
- launchd install/uninstall, Spotlight app builder, install/uninstall scripts.
- Test suite (pytest) covering scheduling, state/expiry, hosts editing,
  duration parsing, config, and reconciliation.
