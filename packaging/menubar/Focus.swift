// Focus — a tiny macOS menu-bar companion for the `focus` CLI.
//
// It shells out to the installed `focus` binary; it contains no blocking
// logic of its own. Live state comes from `focus status --json` (read-only,
// no sudo). On/Off/Break/Auto open Terminal, because they escalate via sudo
// and `focus off` runs the interactive reflection challenge — that friction
// is intentional and belongs in a TTY. Settings, however, are edited in a
// native window here and saved via the macOS admin prompt (no Terminal,
// no browser) using `focus config --import`.
//
// Built as an LSUIElement agent (menu-bar only, no Dock icon). See build.sh.

import Cocoa

// MARK: - Status model (mirrors `focus status --json`)

struct FocusStatus: Decodable {
    struct Override: Decodable { let mode: String?; let remaining_seconds: Int? }
    struct Schedule: Decodable { let work_start: String; let work_end: String; let days: String }
    let status: String            // "blocked" | "open" | "unknown"
    let override: Override
    let reason: String
    let schedule: Schedule
    let always_sites: Int
    let scheduled_sites: Int
    let active_sites: Int
    let version: String
}

func humanizeSeconds(_ secs: Int) -> String {
    if secs >= 3600 {
        let h = secs / 3600, m = (secs % 3600) / 60
        return m > 0 ? "\(h)h \(m)m" : "\(h)h"
    }
    return "\(max(1, (secs + 59) / 60))m"   // round up, never show 0m
}

// MARK: - Shell helpers

/// Resolve the absolute path of the `focus` binary. Prefers known install
/// locations (fast, and immune to shell noise); falls back to a login shell,
/// stripping any shell-integration escape sequences (e.g. OSC `\e]…\a`
/// markers) that some setups print to stdout on startup.
func resolveFocusPath() -> String? {
    let fm = FileManager.default
    let candidates = [
        "/opt/homebrew/bin/focus",
        "/usr/local/bin/focus",
        NSHomeDirectory() + "/miniforge3/bin/focus",
        "/usr/bin/focus",
    ]
    for c in candidates where fm.isExecutableFile(atPath: c) { return c }

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
    proc.arguments = ["-lc", "command -v focus"]
    let out = Pipe(); proc.standardOutput = out; proc.standardError = Pipe()
    do { try proc.run() } catch { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    guard proc.terminationStatus == 0, let raw = String(data: data, encoding: .utf8) else { return nil }
    // Drop OSC (ESC ] … BEL) and CSI (ESC [ … letter) escape sequences.
    let cleaned = raw.replacingOccurrences(
        of: "\u{1b}\\][^\u{07}]*\u{07}|\u{1b}\\[[0-9;]*[A-Za-z]",
        with: "", options: .regularExpression)
    for line in cleaned.components(separatedBy: .newlines).reversed() {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("/"), t.hasSuffix("focus"), fm.isExecutableFile(atPath: t) { return t }
    }
    return nil
}

func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

/// The absolute path of the root LaunchDaemon plist `focus install` writes.
let focusDaemonPlist = "/Library/LaunchDaemons/com.ducpham.focus.daemon.plist"

/// True if *path* is a regular file owned by root and not writable by group or
/// other — i.e. safe to execute with administrator privileges. A non-root user
/// cannot have planted or altered it.
func isRootOwnedSafe(_ path: String) -> Bool {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return false }
    if (attrs[.type] as? FileAttributeType) == .typeSymbolicLink { return false }
    let uid = (attrs[.ownerAccountID] as? NSNumber)?.intValue ?? -1
    let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o777
    return uid == 0 && (perms & 0o022) == 0
}

/// The validated root-owned command recorded in the installed daemon plist:
/// `[interpreter, "-I", launcher]`. Mirrors `installed_root_command()` in
/// service.py. `/Library/LaunchDaemons` is writable only by root, so these
/// arguments were authored by a genuine `sudo focus install` and point at a
/// root-owned interpreter running the vendored, root-owned launcher. We run
/// THIS as root rather than the (possibly user-writable) `focus` binary the
/// menu bar resolves, so a non-root process can never get code run as root by
/// waiting for the user to click a menu item and enter their password.
func installedRootCommand() -> [String]? {
    guard isRootOwnedSafe(focusDaemonPlist),
          let data = FileManager.default.contents(atPath: focusDaemonPlist),
          let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
          let dict = obj as? [String: Any],
          var args = dict["ProgramArguments"] as? [String],
          args.count >= 4, args.last == "tick"
    else { return nil }
    args.removeLast()  // drop the "tick" subcommand; keep interpreter + -I + launcher
    guard (args.last as NSString?)?.lastPathComponent == "focus_daemon.py" else { return nil }
    return args
}

/// Run `focus <args>` read-only (no sudo) and capture output.
func focusRun(_ path: String, _ args: [String]) -> (code: Int32, out: String, err: String) {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: path)
    proc.arguments = args
    let o = Pipe(), e = Pipe(); proc.standardOutput = o; proc.standardError = e
    do { try proc.run() } catch { return (-1, "", "\(error)") }
    let od = o.fileHandleForReading.readDataToEndOfFile()
    let ed = e.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    return (proc.terminationStatus,
            String(data: od, encoding: .utf8) ?? "",
            String(data: ed, encoding: .utf8) ?? "")
}

/// Apply a root `focus` command through the macOS admin-password prompt
/// (osascript `with administrator privileges`). No Terminal. This blocks while
/// the system password dialog is up. Returns whether it applied, whether the
/// user cancelled the password prompt, and any focus error text.
func focusApplyAsRoot(_ path: String, _ args: [String]) -> (ok: Bool, cancelled: Bool, err: String) {
    // Escalation MUST run root-owned code. Prefer the vendored launcher recorded
    // in the (root-only) daemon plist; otherwise the resolved `focus` binary is
    // only acceptable if it is itself root-owned. A user-writable binary (e.g.
    // Homebrew's /opt/homebrew/bin/focus on Apple Silicon) is refused, because
    // running it as root would let any non-root process that overwrote it
    // inherit root the next time the user authenticates.
    let program: [String]
    if let root = installedRootCommand() {
        program = root
    } else if isRootOwnedSafe(path) {
        program = [path]
    } else {
        return (false, false,
                "Refusing to run a user-writable focus as administrator. "
                + "Run `sudo focus install` first — it installs the root-owned "
                + "daemon this app drives.")
    }
    let cmd = (program + args).map(shellQuote).joined(separator: " ")
    let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
    let apple = "do shell script \"\(escaped)\" with administrator privileges"
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    proc.arguments = ["-e", apple]
    let e = Pipe(); proc.standardError = e; proc.standardOutput = Pipe()
    do { try proc.run() } catch { return (false, false, "Could not launch: \(error)") }
    let ed = e.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    if proc.terminationStatus == 0 { return (true, false, "") }
    let msg = String(data: ed, encoding: .utf8) ?? ""
    if msg.contains("User canceled") || msg.contains("-128") { return (false, true, "") }
    if let r = msg.range(of: "focus: error: ") {
        return (false, false, String(msg[r.upperBound...]).components(separatedBy: "\n").first ?? "Failed.")
    }
    return (false, false, "Action failed.")
}

/// Fetch the effective config as a dictionary via `focus config --show`.
func focusConfigDict(_ path: String) -> [String: Any]? {
    let r = focusRun(path, ["config", "--show"])
    guard let start = r.out.firstIndex(of: "{"), let end = r.out.lastIndex(of: "}"),
          let obj = try? JSONSerialization.jsonObject(with: Data(r.out[start...end].utf8)),
          let dict = obj as? [String: Any] else { return nil }
    return dict
}

func reflectionEnabled(_ path: String) -> Bool {
    (focusConfigDict(path)?["reflection"] as? [String: Any])?["enabled"] as? Bool ?? true
}

/// Menu-bar apps are `.accessory` (no Dock icon), but that policy also denies
/// windows keyboard focus. Flip to `.regular` while any titled window is open,
/// and back once they all close.
func updateActivationPolicy() {
    let hasWindow = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
    NSApp.setActivationPolicy(hasWindow ? .regular : .accessory)
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var latest: FocusStatus?
    private var reachable = false
    private var timer: Timer?
    private var settings: SettingsWindowController?
    private var challenge: ChallengeWindowController?
    private var focusPath: String?

    /// A minimal main menu. Without one, standard editing key equivalents
    /// (⌘C/⌘X/⌘V/⌘A/⌘Z) are never dispatched, so text fields in the Settings
    /// window would ignore them — menu-bar-only apps have no menu by default.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Focus", action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        // String selectors: these are responder-chain actions, resolved at runtime.
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)),
                         keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        return main
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        focusPath = resolveFocusPath()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        statusItem.menu = menu
        updateIcon(); rebuildMenu(); refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) { refresh() }

    // MARK: talking to focus

    private func fetchStatus() -> FocusStatus? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-lc", "focus status --json"]
        let out = Pipe(); proc.standardOutput = out; proc.standardError = Pipe()
        do { try proc.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0,
              let text = String(data: data, encoding: .utf8),
              let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") else { return nil }
        return try? JSONDecoder().decode(FocusStatus.self, from: Data(text[start...end].utf8))
    }

    private func refresh() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let status = self?.fetchStatus()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.latest = status; self.reachable = (status != nil)
                self.updateIcon(); self.rebuildMenu()
            }
        }
    }

    // MARK: applying changes (all via the native admin prompt — no Terminal)

    /// Apply a root focus command on a background queue, then refresh. Shows an
    /// alert on genuine failure (not on password-prompt cancel).
    private func apply(_ args: [String], failureTitle: String) {
        guard let path = focusPath ?? resolveFocusPath() else { showCLIMissing(); return }
        focusPath = path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = focusApplyAsRoot(path, args)
            DispatchQueue.main.async {
                self?.refresh()
                if !result.ok && !result.cancelled {
                    let alert = NSAlert()
                    alert.messageText = failureTitle
                    alert.informativeText = result.err.isEmpty ? "The action did not complete." : result.err
                    alert.runModal()
                }
            }
        }
    }

    private func showCLIMissing() {
        let alert = NSAlert()
        alert.messageText = "focus CLI not found"
        alert.informativeText = "Install it first: brew install duc-ph/focus/focus"
        alert.runModal()
    }

    /// Run the native unblock challenge (purpose → acknowledge → reflection),
    /// then apply the given off command. `focus off … --assume-reflected`
    /// applies without re-challenging, since the friction already happened here.
    private func unblock(offArgs: [String]) {
        guard let path = focusPath ?? resolveFocusPath() else { showCLIMissing(); return }
        focusPath = path
        // Order: reflection paragraph → state purpose → confirm acknowledgement.
        var stages: [ChallengeStage] = []
        if reflectionEnabled(path) { stages.append(.reflect) }
        stages.append(contentsOf: [.purpose, .acknowledge])
        challenge = ChallengeWindowController(
            focusPath: path, title: "Unblock", stages: stages) { [weak self] passed in
            self?.challenge = nil
            guard passed else { return }
            self?.apply(offArgs + ["--assume-reflected"], failureTitle: "Could not unblock")
        }
        challenge?.show()
    }

    // MARK: menu bar icon

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let symbol: String, label: String
        switch (reachable, latest?.status) {
        case (true, "blocked"): symbol = "lock.fill";  label = "Focus: sites blocked"
        case (true, "open"):    symbol = "lock.open";   label = "Focus: sites open"
        case (true, _):         symbol = "lock.slash";  label = "Focus: state unknown"
        default:                symbol = "lock.slash";  label = "Focus: CLI not found"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        image?.isTemplate = true
        button.image = image
    }

    // MARK: menu

    private func headerText() -> String {
        guard reachable, let s = latest else { return "focus CLI not found" }
        switch s.status {
        case "blocked":
            if s.override.mode == "on", let r = s.override.remaining_seconds {
                return "Blocked — expires in \(humanizeSeconds(r))"
            }
            return "Blocked (following schedule)"
        case "open":
            if s.override.mode == "off", let r = s.override.remaining_seconds {
                return "On a break — \(humanizeSeconds(r)) left"
            }
            return "Open (following schedule)"
        default: return "State unknown"
        }
    }

    private func actionItem(_ title: String, _ selector: Selector, represented: Any? = nil) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        it.target = self; it.representedObject = represented
        return it
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let header = NSMenuItem(title: headerText(), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        if reachable, let s = latest {
            let sub = NSMenuItem(title: "\(s.schedule.work_start)–\(s.schedule.work_end), \(s.schedule.days) · \(s.always_sites) always + \(s.scheduled_sites) scheduled",
                                 action: nil, keyEquivalent: "")
            sub.isEnabled = false
            menu.addItem(sub)
        }
        menu.addItem(.separator())

        if !reachable {
            let hint = NSMenuItem(title: "Install: brew install duc-ph/focus/focus", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        } else {
            menu.addItem(actionItem("Turn On (block now)", #selector(turnOn(_:))))
            let breakItem = NSMenuItem(title: "Take a Break…", action: nil, keyEquivalent: "")
            let breakMenu = NSMenu()
            for dur in ["15m", "30m", "1h", "2h"] {
                breakMenu.addItem(actionItem("For \(dur)", #selector(takeBreak(_:)), represented: dur))
            }
            breakItem.submenu = breakMenu
            menu.addItem(breakItem)
            menu.addItem(actionItem("Turn Off…", #selector(turnOff(_:))))
            menu.addItem(actionItem("Follow Schedule", #selector(followSchedule(_:))))
            menu.addItem(.separator())
            let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
            settingsItem.target = self
            menu.addItem(settingsItem)
        }

        let refreshItem = NSMenuItem(title: "Refresh", action: #selector(refreshNow(_:)), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Focus Menu Bar", action: #selector(quit(_:)), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    // Blocking direction needs no friction; unblocking runs the challenge first.
    @objc private func turnOn(_ sender: Any?) { apply(["on"], failureTitle: "Could not block") }
    @objc private func followSchedule(_ sender: Any?) {
        apply(["auto"], failureTitle: "Could not switch to schedule")
    }
    @objc private func turnOff(_ sender: Any?) { unblock(offArgs: ["off"]) }
    @objc private func takeBreak(_ sender: NSMenuItem) {
        guard let dur = sender.representedObject as? String else { return }
        unblock(offArgs: ["off", "--for", dur])
    }
    @objc private func refreshNow(_ sender: Any?) { refresh() }
    @objc private func quit(_ sender: Any?) { NSApp.terminate(nil) }

    @objc private func openSettings(_ sender: Any?) {
        guard let path = focusPath ?? resolveFocusPath() else {
            let alert = NSAlert()
            alert.messageText = "focus CLI not found"
            alert.informativeText = "Install it first: brew install duc-ph/focus/focus"
            alert.runModal(); return
        }
        focusPath = path
        if settings == nil {
            settings = SettingsWindowController(focusPath: path) { [weak self] in self?.refresh() }
        }
        settings?.show()
    }
}

// MARK: - Settings window

/// A native settings form. Loads the current config with `focus config --show`
/// (read-only) and saves it back with `focus config --import <tmp>` run via the
/// macOS admin prompt, so no Terminal or browser is involved.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let focusPath: String
    private let onSaved: () -> Void
    private var window: NSWindow?
    private var config: [String: Any] = [:]
    private var loadedReflectionEnabled = true
    private var challenge: ChallengeWindowController?

    private let startField = NSTextField(string: "09:00")
    private let endField = NSTextField(string: "18:00")
    private var dayChecks: [NSButton] = []
    private let breakField = NSTextField(string: "30m")
    private let reflectionCheck = NSButton(checkboxWithTitle: "Require reflection challenge to turn off",
                                           target: nil, action: nil)
    private let blocklistView = NSTextView()
    private let alwaysView = NSTextView()
    private let statusLabel = NSTextField(labelWithString: "")

    private let dayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    init(focusPath: String, onSaved: @escaping () -> Void) {
        self.focusPath = focusPath; self.onSaved = onSaved
        super.init()
    }

    func show() {
        if window == nil { buildWindow() }
        loadConfig()
        window?.center()
        NSApp.setActivationPolicy(.regular)      // let the window take keyboard focus
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { updateActivationPolicy() }
    }

    // MARK: layout

    private func row(_ label: String, _ control: NSView) -> NSStackView {
        let l = NSTextField(labelWithString: label)
        l.alignment = .right
        l.setContentHuggingPriority(.required, for: .horizontal)
        l.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let stack = NSStackView(views: [l, control])
        stack.orientation = .horizontal
        stack.alignment = .firstBaseline
        stack.spacing = 8
        return stack
    }

    private func makeTextArea(_ view: NSTextView, height: CGFloat) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = view
        view.isEditable = true
        view.isRichText = false
        view.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.autoresizingMask = [.width]
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: 380).isActive = true
        return scroll
    }

    private func buildWindow() {
        for f in [startField, endField, breakField] {
            f.widthAnchor.constraint(equalToConstant: 80).isActive = true
        }
        let hours = NSStackView(views: [startField, NSTextField(labelWithString: "to"), endField])
        hours.spacing = 6

        let dayStack = NSStackView()
        dayStack.spacing = 4
        for name in dayNames {
            let b = NSButton(checkboxWithTitle: name, target: nil, action: nil)
            dayChecks.append(b); dayStack.addView(b, in: .leading)
        }

        let scheduledScroll = makeTextArea(blocklistView, height: 130)
        let alwaysScroll = makeTextArea(alwaysView, height: 90)

        statusLabel.textColor = .systemRed
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 3

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"                 // Esc
        let save = NSButton(title: "Save", target: self, action: #selector(save(_:)))
        save.keyEquivalent = "\r"                        // Return
        let buttons = NSStackView(views: [NSView(), cancel, save])
        buttons.spacing = 10

        let title = NSTextField(labelWithString: "Focus Settings")
        title.font = NSFont.boldSystemFont(ofSize: 15)

        let content = NSStackView(views: [
            title,
            row("Work hours", hours),
            row("Days", dayStack),
            row("Break length", breakField),
            row("", reflectionCheck),
            NSTextField(labelWithString: "Blocked on schedule (opens during a break):"),
            scheduledScroll,
            NSTextField(labelWithString: "Always blocked (ignores schedule; a break still opens these):"),
            alwaysScroll,
            statusLabel,
            buttons,
        ])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        content.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        content.translatesAutoresizingMaskIntoConstraints = false
        buttons.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -40).isActive = true

        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 640),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = "Focus Settings"
        win.delegate = self
        win.contentView = content
        win.isReleasedWhenClosed = false
        window = win
    }

    // MARK: load / save

    private func runFocus(_ args: [String]) -> (code: Int32, out: String, err: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-lc", ([focusPath] + args).map(shellQuote).joined(separator: " ")]
        let o = Pipe(), e = Pipe(); proc.standardOutput = o; proc.standardError = e
        do { try proc.run() } catch { return (-1, "", "\(error)") }
        let od = o.fileHandleForReading.readDataToEndOfFile()
        let ed = e.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (proc.terminationStatus,
                String(data: od, encoding: .utf8) ?? "",
                String(data: ed, encoding: .utf8) ?? "")
    }

    private func loadConfig() {
        statusLabel.stringValue = ""
        let result = runFocus(["config", "--show"])
        guard let start = result.out.firstIndex(of: "{"),
              let end = result.out.lastIndex(of: "}"),
              let obj = try? JSONSerialization.jsonObject(with: Data(result.out[start...end].utf8)),
              let dict = obj as? [String: Any] else {
            statusLabel.stringValue = "Could not read current config."
            return
        }
        config = dict
        let schedule = dict["schedule"] as? [String: Any] ?? [:]
        startField.stringValue = schedule["work_start"] as? String ?? "09:00"
        endField.stringValue = schedule["work_end"] as? String ?? "18:00"
        let days = Set(schedule["days"] as? [Int] ?? [0, 1, 2, 3, 4])
        for (i, b) in dayChecks.enumerated() { b.state = days.contains(i) ? .on : .off }
        breakField.stringValue = (dict["break"] as? [String: Any])?["default_duration"] as? String ?? "30m"
        let reflection = dict["reflection"] as? [String: Any] ?? [:]
        loadedReflectionEnabled = reflection["enabled"] as? Bool ?? true
        reflectionCheck.state = loadedReflectionEnabled ? .on : .off
        blocklistView.string = (dict["blocklist"] as? [String] ?? []).joined(separator: "\n")
        alwaysView.string = (dict["always_blocklist"] as? [String] ?? []).joined(separator: "\n")
    }

    private func hostsFrom(_ view: NSTextView) -> [String] {
        view.string.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
    }

    @objc private func cancel(_ sender: Any?) { window?.close() }

    @objc private func save(_ sender: Any?) {
        // Mutate only the edited keys so advanced fields we don't surface
        // (reflection timings, etc.) are preserved.
        var schedule = config["schedule"] as? [String: Any] ?? [:]
        schedule["work_start"] = startField.stringValue.trimmingCharacters(in: .whitespaces)
        schedule["work_end"] = endField.stringValue.trimmingCharacters(in: .whitespaces)
        schedule["days"] = dayChecks.enumerated().compactMap { $0.element.state == .on ? $0.offset : nil }
        config["schedule"] = schedule

        var brk = config["break"] as? [String: Any] ?? [:]
        brk["default_duration"] = breakField.stringValue.trimmingCharacters(in: .whitespaces)
        config["break"] = brk

        var reflection = config["reflection"] as? [String: Any] ?? [:]
        reflection["enabled"] = (reflectionCheck.state == .on)
        config["reflection"] = reflection

        config["blocklist"] = hostsFrom(blocklistView)
        config["always_blocklist"] = hostsFrom(alwaysView)

        guard let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted]) else {
            statusLabel.stringValue = "Could not encode config."; return
        }
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("focus-config-\(UUID().uuidString).json")
        do {
            try data.write(to: tmp)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
        } catch {
            statusLabel.stringValue = "Could not write temp file."; return
        }

        // Changing settings requires the reflection challenge too (when it is
        // enabled). Run it natively, then import via the admin prompt.
        if loadedReflectionEnabled {
            statusLabel.stringValue = ""
            challenge = ChallengeWindowController(
                focusPath: focusPath, title: "Confirm settings change", stages: [.reflect]) { [weak self] passed in
                self?.challenge = nil
                guard let self = self else { return }
                if passed { self.importConfig(from: tmp) }
                else { try? FileManager.default.removeItem(at: tmp) }
            }
            challenge?.show()
        } else {
            importConfig(from: tmp)
        }
    }

    private func importConfig(from tmp: URL) {
        let result = focusApplyAsRoot(focusPath, ["config", "--import", tmp.path])
        try? FileManager.default.removeItem(at: tmp)
        if result.ok {
            window?.close(); onSaved()
        } else if result.cancelled {
            statusLabel.stringValue = ""
        } else {
            statusLabel.stringValue = result.err.isEmpty ? "Save failed. Check your entries." : result.err
        }
    }
}

// MARK: - Native challenge flow

/// A text view that blocks paste/drag so the user must actually type. `allowPaste`
/// re-enables it for the free-text purpose step. Substitutions are disabled so
/// typed text matches the target byte-for-byte.
final class NoPasteTextView: NSTextView {
    var allowPaste = false

    override func paste(_ sender: Any?) {
        if allowPaste { super.paste(sender) } else { NSSound.beep() }
    }
    override func pasteAsPlainText(_ sender: Any?) {
        if allowPaste { super.pasteAsPlainText(sender) } else { NSSound.beep() }
    }
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        allowPaste ? super.readSelection(from: pboard, type: type) : false
    }
}

enum ChallengeStage { case purpose, acknowledge, reflect }

/// Runs a sequence of typed challenges in one native window. On success the
/// completion is called with `true`; cancel or closing the window calls `false`.
final class ChallengeWindowController: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private let focusPath: String
    private let stages: [ChallengeStage]
    private let titleText: String
    private let completion: (Bool) -> Void

    private var idx = 0
    private var finished = false
    private var purpose = ""
    private var target = ""          // exact text required for acknowledge/reflect

    private var window: NSWindow?
    private let promptLabel = NSTextField(wrappingLabelWithString: "")
    private let targetLabel = NSTextField(wrappingLabelWithString: "")
    private let input = NoPasteTextView()
    private let hint = NSTextField(labelWithString: "")
    private let continueButton = NSButton(title: "Continue", target: nil, action: nil)

    private let ackTemplates = [
        "I will do exactly what I said and stop when it is done.",
        "This is a deliberate choice, not an impulse or a habit.",
        "I have a real reason and I will not lose myself in the feed.",
        "I am opening this on purpose and I will close it on purpose.",
        "My time is worth more than the next thing the feed shows me.",
    ]

    init(focusPath: String, title: String, stages: [ChallengeStage], completion: @escaping (Bool) -> Void) {
        self.focusPath = focusPath
        self.titleText = title
        self.stages = stages.isEmpty ? [.reflect] : stages
        self.completion = completion
        super.init()
    }

    func show() {
        buildWindow()
        presentStage()
        window?.center()
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildWindow() {
        promptLabel.font = NSFont.systemFont(ofSize: 13)

        targetLabel.isSelectable = false     // can't select/copy the text to type
        targetLabel.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
        targetLabel.textColor = .secondaryLabelColor
        let targetBox = NSBox()
        targetBox.boxType = .custom
        targetBox.fillColor = .textBackgroundColor
        targetBox.cornerRadius = 6
        targetBox.contentView = targetLabel
        targetLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            targetLabel.topAnchor.constraint(equalTo: targetBox.topAnchor, constant: 8),
            targetLabel.bottomAnchor.constraint(equalTo: targetBox.bottomAnchor, constant: -8),
            targetLabel.leadingAnchor.constraint(equalTo: targetBox.leadingAnchor, constant: 10),
            targetLabel.trailingAnchor.constraint(equalTo: targetBox.trailingAnchor, constant: -10),
        ])

        input.isRichText = false
        input.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.isAutomaticTextReplacementEnabled = false
        input.isAutomaticSpellingCorrectionEnabled = false
        input.isGrammarCheckingEnabled = false
        input.isContinuousSpellCheckingEnabled = false
        input.delegate = self
        let scroll = NSScrollView()
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.documentView = input
        input.autoresizingMask = [.width]
        scroll.heightAnchor.constraint(equalToConstant: 90).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: 440).isActive = true

        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelTapped(_:)))
        cancel.keyEquivalent = "\u{1b}"
        continueButton.target = self
        continueButton.action = #selector(continueTapped(_:))
        continueButton.isEnabled = false
        let buttons = NSStackView(views: [NSView(), cancel, continueButton])
        buttons.spacing = 10

        let content = NSStackView(views: [promptLabel, targetBox, scroll, hint, buttons])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        promptLabel.widthAnchor.constraint(equalToConstant: 440).isActive = true
        targetBox.widthAnchor.constraint(equalToConstant: 440).isActive = true
        buttons.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -40).isActive = true

        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = titleText
        win.delegate = self
        win.contentView = content
        win.isReleasedWhenClosed = false
        window = win
    }

    private func presentStage() {
        input.string = ""
        continueButton.isEnabled = false
        switch stages[idx] {
        case .purpose:
            input.allowPaste = true
            promptLabel.stringValue = "Before unblocking, state your purpose.\nWhat exactly will you do? (at least \(20) characters)"
            targetLabel.stringValue = " "
            hint.stringValue = "Be specific — you'll be asked to confirm this."
        case .acknowledge:
            input.allowPaste = false
            target = generateAcknowledgement()
            promptLabel.stringValue = "You said you want to:\n    \(purpose)\n\nIs that worth revisiting social media right now?\nType the line below exactly to continue:"
            targetLabel.stringValue = target
            hint.stringValue = "This changes every time — you have to read it."
        case .reflect:
            input.allowPaste = false
            let r = focusRun(focusPath, ["reflection"])
            target = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
            if target.isEmpty { target = "I choose to use my time with intention." }
            promptLabel.stringValue = "Type this reflection exactly to continue:"
            targetLabel.stringValue = target
            hint.stringValue = "Pasting is disabled on purpose."
        }
        window?.makeFirstResponder(input)
    }

    private func generateAcknowledgement() -> String {
        let template = ackTemplates.randomElement() ?? ackTemplates[0]
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let code = String((0..<5).map { _ in alphabet.randomElement()! })
        return "\(template) Code: \(code)"
    }

    /// For the typed stages, accept only the correct next character — a typo is
    /// simply not entered (like the terminal), so there's nothing to hunt down.
    /// The purpose stage is free text and allows anything.
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                  replacementString: String?) -> Bool {
        if stages[idx] == .purpose { return true }
        guard let repl = replacementString else { return true }
        let currentLen = (textView.string as NSString).length
        // Deletion: allow only when trimming from the end (keeps a valid prefix).
        if repl.isEmpty {
            return affectedCharRange.location + affectedCharRange.length == currentLen
        }
        // Insertion: a single character, appended at the end, matching the target.
        let targetNS = target as NSString
        let atEnd = affectedCharRange.location == currentLen && affectedCharRange.length == 0
        if atEnd, repl.count == 1, currentLen < targetNS.length,
           repl == targetNS.substring(with: NSRange(location: currentLen, length: 1)) {
            return true
        }
        NSSound.beep()
        return false
    }

    // Validation as the user types.
    func textDidChange(_ notification: Notification) {
        let text = input.string
        switch stages[idx] {
        case .purpose:
            purpose = text.trimmingCharacters(in: .whitespacesAndNewlines)
            continueButton.isEnabled = purpose.count >= 20
        case .acknowledge, .reflect:
            continueButton.isEnabled = text == target
        }
    }

    @objc private func continueTapped(_ sender: Any?) {
        guard continueButton.isEnabled else { return }
        idx += 1
        if idx >= stages.count { finish(true) } else { presentStage() }
    }

    @objc private func cancelTapped(_ sender: Any?) { finish(false) }

    func windowWillClose(_ notification: Notification) {
        if !finished { finish(false) }
        DispatchQueue.main.async { updateActivationPolicy() }
    }

    private func finish(_ ok: Bool) {
        guard !finished else { return }
        finished = true
        completion(ok)
        window?.close()
    }
}

// MARK: - main

// Single instance only: a login agent and a manual launch must not produce two
// menu-bar icons. If another copy is already running, quietly step aside.
if let bundleID = Bundle.main.bundleIdentifier {
    let me = ProcessInfo.processInfo.processIdentifier
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .filter { $0.processIdentifier != me }
    if !others.isEmpty { exit(0) }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // no Dock icon; menu-bar only
let delegate = AppDelegate()
app.delegate = delegate
app.run()
