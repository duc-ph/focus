# Security model

focus edits `/etc/hosts` as root via a launchd daemon, so it takes the
privilege boundary seriously. This documents the model and the deliberate
trade-offs.

## Threat model

The adversary is a **non-root local process** (malware running as you, another
local user on a shared Mac, or a poisoned shell environment) trying to use
focus to gain root or corrupt the system. `brew install` and `pip install`
never run as root; only `sudo focus install` / `uninstall` / `on` / `off` do,
and each re-escalates explicitly.

## Controls

- **Explicit, minimal escalation through root-owned code.** Privileged commands
  re-exec via `/usr/bin/sudo` (absolute path) and pass **no environment** —
  never `sudo -E`. Crucially, they do **not** re-exec the interpreter/package
  the user happens to have installed (`/opt/homebrew`, `~/miniforge3`, a venv in
  `$HOME` — all writable without a password on a typical Mac). Instead every
  privileged action after install re-execs the **validated root-owned command
  recorded in the daemon's LaunchDaemon plist** (`installed_root_command`): a
  root-owned interpreter running the vendored launcher in isolated mode. The
  plist lives in `/Library/LaunchDaemons`, writable only by root, so those
  arguments were authored by a real `sudo focus install`. The menu-bar app does
  the same — it runs that root-owned command via the admin prompt, and **refuses
  to run a user-writable `focus` binary as root**. As a result, code running
  merely as the installing user (no password) cannot get itself executed as root
  by overwriting the install and waiting for the next `focus on`/`off` or menu
  click. The one exception is `focus install` itself (see *Bootstrap trust*).
- **Env overrides ignored as root.** `FOCUS_CONFIG` / `FOCUS_STATE` /
  `FOCUS_LOG_DIR` exist only to keep the test-suite off real files; they are
  ignored whenever `euid == 0`.
- **Input validation before root writes.** Blocklist entries must be bare
  hostnames (`config.py`), so nothing a config can contain injects extra lines
  or aliases into `/etc/hosts`. The renderer strips whitespace as a second
  layer.
- **Root runs a vendored, root-owned copy.** A LaunchDaemon executes its
  program as root at every boot/tick, so it must never import code from a
  location a non-root user can write — which includes ordinary installs
  (`~/miniforge3`, `/opt/homebrew`, a venv in `$HOME`, an app bundle in
  `~/Applications`). `focus install` therefore snapshots the (pure-stdlib)
  package into `/usr/local/focus/lib` (root-owned, under `root:wheel`
  `/usr/local`) and points the daemon at a **validated root-owned interpreter**
  (the current one if it is already root-owned, else `/usr/bin/python3`) running
  that snapshot in isolated mode (`python3 -I`, which ignores `$PYTHONPATH`, the
  `PYTHON*` environment, and user site-packages; the interpreter and launcher
  are absolute paths, so `$PATH` is never consulted). If no root-owned
  interpreter is available, installation fails loudly rather than baking a
  user-writable program path into a root plist. As a result, code executing
  merely as the installing user — with no password — can no longer replace what
  the root daemon runs.
- **Directory hardening.** As root, focus verifies its config/state
  directories are root-owned, non-symlinked and not group/other-writable
  before trusting them, and creates them `root:wheel` 0755.
- **Resilient daemon.** Malformed or hostile config/state never crashes the
  root reconcile loop; a bad pass is skipped and the hosts file is left as-is.

### Bootstrap trust (`focus install`)

`focus install` is the one privileged command that runs the *current* (freshly
installed/upgraded) code as root — it has to, in order to snapshot that code
into the root-owned vendored copy every other command then runs from. So the
security model trusts the package **at install time**: whatever `focus_blocker`
is on disk when you run `sudo focus install` is what gets vendored and run as
root thereafter. Even the bootstrap refuses a *world-writable* interpreter path.

Practical guidance for multi-user machines: install focus to a root-owned prefix
where possible, keep write access to the install location restricted to trusted
admins, and re-run `sudo focus install` after upgrading so the vendored copy is
refreshed from the new code. Note that Apple-Silicon Homebrew's `/opt/homebrew`
is owned by the installing user; that is acceptable for the *install* step (you
are choosing to trust it then), but it is why day-to-day actions deliberately do
**not** re-run code from there.

## Editing config

Settings are edited only in the Focus menu-bar app's native window. It reads the
current config with `config --show` (read-only) and saves by writing the edited
JSON to a per-user temp file (mode 0600) and running `config --import` via the
macOS admin prompt, which validates it and writes the root-owned config file.
There is no network server and no browser involved. `Config.from_dict` validates
every field (blocklist entries must be bare hostnames), so a malformed import is
rejected rather than written.

## Reporting

Found something? Open a private security advisory on the GitHub repo rather
than a public issue.
