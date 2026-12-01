<p align="center">
  <img src="app/AppIcon.png" width="128" alt="Focus app icon">
</p>

<h1 align="center">Focus</h1>

<p align="center">
  A website blocker for Mac that is easy to turn on and deliberately hard to turn off.
</p>

---

Focus blocks the sites that eat your time. When you want one back, it does not
say no — it makes you slow down, type out why, and enter your password. Most
impulses do not survive that.

It lives in the menu bar as a small lock: **closed** means sites are blocked,
**open** means they are not.

## What it does

**Blocks from the first minute.** Right after setup, Focus is already blocking:

| | Blocked | Sites to start with |
|---|---|---|
| **Always blocked** | around the clock | Facebook, X / Twitter, Instagram, TikTok, Reddit, Threads, Snapchat, Pinterest, Discord, VnExpress |
| **Blocked on schedule** | during work hours (09:00–18:00, Monday to Friday) | Messenger, YouTube, WhatsApp, Telegram |

Both lists, the hours and the days are yours to change in Settings.

**Lets you take a real break.** Choose a break of 5 minutes to 2 hours. Every
site opens, the time left counts down next to the lock, and blocking comes
back by itself when the time is up.

**Makes unblocking slow on purpose.** Before anything opens up, you have to:

1. type a short reflection paragraph, exactly as shown,
2. write what you are about to do (at least 20 characters),
3. type a confirmation line that is different every time,
4. enter your Mac password.

Typos are simply not accepted and pasting does not work. There is no shortcut,
and that is the point.

**Blocking more is always quick.** Adding a site or blocking early takes only
your password.

**Keeps going without the app.** Blocking continues when Focus is quit, after
a restart, and after a macOS update.

## Install

You need a Mac with macOS 13 or newer. Nothing else.

1. **Open** `Focus-<version>.dmg` and **drag Focus onto the Applications folder**.
2. **Open Focus** from Applications. The first time, macOS says it cannot
   verify the app. That is expected. Click **Done**, then:
   - open **System Settings → Privacy & Security**,
   - scroll down to "Focus was blocked…" and click **Open Anyway**,
   - confirm with your password or Touch ID.

   You only do this once.
3. **Click Install** in the window that appears and enter your Mac password.
   Focus never sees the password; macOS asks for it in its own dialog.

The lock appears in the menu bar, sites are blocked, and Focus starts by
itself every time you log in.

Nothing happens until you click Install. **Not Now** just closes Focus; open
it again whenever you are ready.

## The menu

Click the lock. The menu shows what is going on and only the choices that make
sense at that moment.

| When | You can |
|---|---|
| Sites are blocked | **Take a Break** for a set time, or **Turn Off Blocking…** until you turn it back on |
| It is outside work hours | also **Block Scheduled Sites Now**, to block the work-hours sites early |
| You are on a break | **End Break Now** |
| Blocking is turned off | **Turn Blocking Back On** |
| You blocked the scheduled sites early | **Go Back to the Schedule** |

**Settings…**, **Uninstall…** and **Quit Focus** are always there.

## Settings

- **Work hours and days** — when the scheduled sites are blocked.
- **Blocked on schedule** — sites blocked only during work hours.
- **Always blocked** — sites blocked at any hour. A break still opens them.

Write one site per line, like `messenger.com`. You can paste a full web
address and Focus trims it. The `www.` address is blocked along with it, and so
are the usual extra addresses of popular sites, such as the mobile versions of
Facebook, Reddit and YouTube. An unusual address of another site, say
`news.example.com`, needs its own line.

A change that blocks less — removing a site, moving it off the always list,
changing the hours or days — counts as unblocking and needs the full challenge.

## Good to know

**Quitting does not unblock.** Quit Focus only removes the lock from the menu
bar. To get it back, open Focus from Applications.

**Updating.** Quit Focus, drag the new version into Applications to replace the
old one, open it, and click **Update…**. Your settings are kept.

**Uninstalling.** Choose **Uninstall…** from the menu. After the challenge and
your password, every site is unblocked and Focus removes everything it
installed. Then drag Focus to the Trash. Dragging it to the Trash *without*
uninstalling first leaves the sites blocked.

**A browser may remember a site for a moment.** If a page still loads right
after blocking starts, close the tab or restart the browser.

## Under the hood

Focus blocks sites by editing a system file on your Mac that tells it where
websites live. A small background helper checks once a minute that the file
matches your settings, the clock and any break in progress. Nothing leaves
your Mac: no account, no tracking, no network connection.

[SECURITY.md](SECURITY.md) explains how the administrator rights are kept
safe. To build Focus yourself, run `scripts/build-dmg.sh`;
[CLAUDE.md](CLAUDE.md) describes the code.

## License

MIT — see [LICENSE](LICENSE).
