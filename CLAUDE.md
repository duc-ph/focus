# focus

macOS site blocker built around friction: unblocking must stay deliberately
hard. Used by a non-programmer owner and a few friends on stock Macs — prefer
reliability and fewer moving parts over features, and explain changes in plain
language. Swift only (Foundation/AppKit), no dependencies, no Xcode project.

## Layout

- `Sources/FocusCore/` — all logic, fully tested. `Reconciler` is the single
  source of truth: config + state + clock → what `/etc/hosts` should contain.
  Also the rules the app follows: `AdminPrompt` (what may run as root, and
  running it), `Setup` (not installed / older daemon / needs update / ready),
  `LoginAgent` (start at login), `Challenge` (which steps a change needs),
  `ChallengeSession` (one run of the typing challenge, start to "passed"),
  `Service` (install / uninstall), `Sites` (a blocklist entry is a site name
  like `messenger.com`; `Sites` turns it into the addresses to block — the
  name, `www.`, known extras — and is the only place that does). `Subprocess` is the only place another
  program is started.
- `Sources/focus-helper/` — the root helper executable. One file; everything
  it does is `HelperCLI` in FocusCore.
- `Sources/Focus/` — the menu-bar app, the only front-end. AppKit windows and
  menus only; it has no tests, so keep logic out of it and in FocusCore.
- `Tests/FocusCoreTests/` — XCTest; uses temp folders, never the real system.
- `scripts/build-dmg.sh` — builds `dist/Focus-<version>.dmg`. Optional icon:
  `app/AppIcon.png`. It has Finder arrange the disk-image window (app left,
  Applications right) over the picture drawn by `scripts/dmg-background.swift`;
  the icon positions in the two files go together.

## How the pieces talk

- Setup copies `focus-helper` from the app bundle to the root-owned
  `/Library/focus/bin` and installs a LaunchDaemon that runs
  `focus-helper tick` every 60s.
- The app reads state in-process (`Status.current`, `Config.load` — the files
  are world-readable) and changes things only by running the installed helper
  through the macOS admin-password prompt (`Privileged.run` →
  `AdminPrompt.run`, which builds the command with `AdminPrompt.commandLine`).
- Every helper command that changes something (the tick included) holds an
  exclusive lock on `/Library/focus/var/focus.lock`, so two never interleave.
- Saving settings: the app writes a draft file and passes its SHA-256 on the
  helper's command line (`import-config FILE --sha256 HEX`); the helper
  refuses a file that does not match.
- Config and state: `/Library/focus/etc/config.json`,
  `/Library/focus/var/state.json`. The JSON formats are the same as the old
  Python engine's and must stay compatible.
- A per-user LaunchAgent (`~/Library/LaunchAgents/com.ducpham.focus.menubar.plist`)
  starts the app at login; the app rewrites it on launch if missing or stale.

## Rules

- Root only ever executes root-owned code (see SECURITY.md). The app may run
  as root only the installed helper from `Service.installedHelperPath`, or the
  bundled helper with the single argument `install`. Never add another path.
- No unblock path may skip the challenge (reflection → purpose →
  acknowledgement) or the admin prompt. Settings changes that block less
  count as an unblock (`Challenge.settingsStages`), and so does "Follow
  Schedule" when it drops a manual "on" that the schedule would not cover
  right now (`Challenge.followScheduleStages`). The challenge window only
  renders `ChallengeSession`; it must not grow rules of its own.
- Nothing is installed or registered unless the app runs from `/Applications`,
  and nothing before the user clicks Install: until then there is no menu-bar
  icon and no login item, only the setup window, and closing it quits the app.
- Test-first for anything with logic. The version lives only in
  `Sources/FocusCore/Version.swift`.

## Commands

- `swift test` — the whole suite. `swift build` must stay warning-free.
- `scripts/build-dmg.sh` — build the disk image; it installs nothing.
- Never run sudo, launch the app, or touch `/Applications`, `/Library`,
  `~/Library/LaunchAgents` or `/etc/hosts` on the owner's machine — the live
  blocker runs there. Ask the owner to install a new build themselves:
  1. Quit the Focus that is running (lock icon → Quit). An old copy left
     running makes the new one show "An older Focus is still running" and exit.
  2. Open the dmg and drag Focus to Applications (replace the old one).
  3. Open Focus from Applications and click **Update…**. When upgrading from
     the old Python version there is no Update…: the app shows
     **Finish setup… / Install** instead (worded as an upgrade). Settings are
     kept either way.
