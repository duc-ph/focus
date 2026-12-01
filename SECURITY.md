# Security model

Focus edits `/etc/hosts`, which needs administrator (root) rights. This
document says who is trusted with those rights, and the deliberate limits.

## The pieces

- **Focus.app** — the menu-bar app. Runs as you, never as root.
- **focus-helper** — a small program that does everything needing root. Setup
  copies it from the app into `/Library/focus/bin`, which only root can change.
  macOS (launchd) runs `focus-helper tick` as root once a minute.

## Threat model

The adversary is a **program running as you without your password** (malware,
a poisoned download, another non-admin user) trying to use Focus to become
root or damage the system. Someone who already has your admin password is
outside the model: they can do anything on the Mac anyway.

## Controls

- **After setup, root only ever runs the root-owned helper.** Every privileged
  action in the app (On, Off, Break, Follow Schedule, saving Settings,
  Uninstall) goes through the macOS admin prompt and runs exactly one program:
  the helper named in the daemon's plist in `/Library/LaunchDaemons`. Before
  each use the app checks (`Service.installedHelperPath`) that the plist and
  the helper are regular files, owned by root, not writable by anyone else, not
  symlinks, inside directories with the same properties, and that the plist
  has the expected shape. If any check fails the app refuses to act and offers
  setup instead — it never falls back to the copy inside the app bundle. So
  replacing files in `/Applications/Focus.app` (which an admin user can do
  without a password) does not get that code run as root when you next click a
  menu item. The decision is made in one tested function,
  `AdminPrompt.commandLine`.
- **Install-time trust (the one exception).** Setup and Update run the helper
  *inside the app bundle* as root, with the single argument `install`, so it
  can copy itself into place. Whatever is in the app at the moment you click
  Install and type your password is what becomes the root helper. This cannot
  be avoided without a paid Apple developer identity: only install a Focus you
  got from someone you trust, and treat the Install/Update password prompt as
  the moment you are trusting it. The app refuses to install from anywhere but
  `/Applications` (not from the disk image or a temporary location).
- **Passwords are never handled by Focus.** The password is typed into macOS's
  own dialog (`osascript … with administrator privileges`) and never reaches
  the app or the helper.
- **Nothing you can type becomes a command.** Every argument passed through
  the admin prompt is quoted for the shell and escaped for AppleScript
  (`AdminPrompt.appleScript`, tested against a real shell).
- **Settings are validated by root, not trusted from the app.** To save
  settings the app writes a draft file readable only by you (mode 0600) and
  asks the helper to import it. The helper refuses symlinks and non-files,
  never reads more than 1 MB, and validates every field; blocklist entries
  must be bare hostnames, so nothing in a config can add extra lines to
  `/etc/hosts`. The hosts-file writer strips whitespace as a second layer.
- **The settings you approved are the settings that get saved.** The app
  puts the SHA-256 digest of the draft it wrote on the helper's command line
  (`import-config FILE --sha256 …`), and that command line is what you approve
  with your password. The helper hashes the bytes it actually read and saves
  nothing if they differ, so another program running as you cannot swap the
  draft for its own between the typing challenge and the save. The digest is
  mandatory.
- **Directory hardening.** As root, the helper verifies that `/Library/focus`
  and its sub-folders are root-owned, not symlinks and not writable by others
  before using them, creates them `root:wheel` 0755, and writes files
  atomically without following symlinks. Uninstall refuses to delete through a
  symlinked or untrusted directory.
- **Minimal environment, no search path.** The helper calls system tools by
  absolute path with an empty environment, and reads no environment variables
  itself. The app starts the password prompt (`/usr/bin/osascript`) with a
  small fixed environment — `PATH=/usr/bin:/bin:/usr/sbin:/sbin` plus `HOME`,
  `USER`, `LOGNAME`, `TMPDIR` and `__CF_USER_TEXT_ENCODING` — instead of
  whatever the app itself was started with. The app and the helper are signed
  with the hardened runtime, so macOS ignores `DYLD_*` library injection for
  them.
- **A bad file never breaks the helper.** A malformed config makes the
  once-a-minute pass skip, leaving the hosts file as it is. A malformed state
  file is treated as "no override", and the pass proceeds on the schedule.
- **One change at a time.** Every helper command that changes something
  holds an exclusive lock on a root-owned file in `/Library/focus/var`, so the
  once-a-minute pass and a menu action cannot overwrite each other's work.
- **The hosts file is edited narrowly.** Only the block between Focus's two
  marker lines is touched. If the block is damaged (no end marker), only lines
  Focus itself writes are removed.

## Limitations (by design)

- **The friction is in the app, not in the system.** Anyone with the admin
  password can skip the typing challenge, for example by running
  `sudo /Library/focus/bin/focus-helper off` in Terminal or editing
  `/etc/hosts` by hand. Focus needs admin rights to block sites, and an admin
  can always undo that. Focus makes giving in slower; it cannot make blocking
  tamper-proof against its own administrator.
- **The app is ad-hoc signed.** macOS cannot verify who built it, which is why
  the first launch needs **Open Anyway** in System Settings. macOS therefore
  does not protect the app bundle from being modified either — see
  *Install-time trust* above. Building with `CODESIGN_IDENTITY` and
  `NOTARIZE_PROFILE` (a paid Apple Developer account) removes this limitation.
- **The start-at-login file is yours.** `~/Library/LaunchAgents/
  com.ducpham.focus.menubar.plist` is owned by you and only starts the app as
  you; it grants no privileges.

## Reporting

Found something? Open a private security advisory on the GitHub repo rather
than a public issue.
