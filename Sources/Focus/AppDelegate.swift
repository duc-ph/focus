import AppKit
import FocusCore

/// The menu-bar icon, its menu, and what each menu item does.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var timer: Timer?

    private var setup = SetupState.notInstalled
    private var status: Status?
    /// Asking the helper for its version starts a program; only do that when the helper file changes.
    private let helperVersion = VersionCache()
    /// True while a password prompt (or the action behind it) is running.
    private var rootActionInFlight = false

    private var settingsWindow: SettingsWindowController?
    private var setupWindow: SetupWindowController?
    private var challenge: ChallengeWindowController?

    // MARK: launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        statusItem.menu = menu

        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(openMainWindow(_:)), name: reopenNotification, object: nil)

        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }

        // Until the user clicks Install, Focus does nothing at all: no
        // menu-bar icon, no login item, only the setup window. Closing that
        // window quits the app.
        if setup.isInstalled { startAtLogin() }
        if !isReady { showSetup() }
    }

    /// Start at login. Does nothing unless running from /Applications.
    private func startAtLogin() {
        _ = try? LoginAgent.ensure(plistPath: LoginAgent.plistPath(), executable: Privileged.appExecutable)
    }

    /// Focus was opened again while already running: show a window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openMainWindow(nil)
        return false
    }

    @objc private func openMainWindow(_ sender: Any?) {
        refresh()
        if isReady { openSettings(nil) } else { showSetup() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) { refresh() }

    /// Without a main menu the standard editing keys (⌘C ⌘V ⌘A ⌘Z) never
    /// reach the text fields in the Settings window.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(actionItem("Quit Focus", #selector(quit(_:)), key: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        // These go to whichever text field has the keyboard, so no target is set.
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        return main
    }

    // MARK: reading the current state (no privileges needed)

    /// The helper is installed and is the same version as this app.
    private var isReady: Bool {
        if case .ready = setup { return true }
        return false
    }

    private func refresh() {
        setup = Setup.state(plist: Paths.production.plistFile, versionOutput: helperVersion.output)
        status = try? Status.current(paths: .production)
        statusItem.isVisible = setup.isInstalled  // nothing in the menu bar before Install
        updateIcon()
        rebuildMenu()
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let symbol: String, label: String
        switch status?.blocking {
        case .blocked?: symbol = "lock.fill"; label = "Focus: sites blocked"
        case .open?: symbol = "lock.open"; label = "Focus: sites open"
        default: symbol = "lock.slash"; label = "Focus: state unknown"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        image?.isTemplate = true
        button.image = image
        // During a break the time left sits next to the lock.
        button.title = status?.menuBarText.map { " " + $0 } ?? ""
        button.imagePosition = .imageLeading
        button.setAccessibilityLabel(label)
    }

    // MARK: menu

    private func actionItem(_ title: String, _ selector: Selector, key: String = "",
                            represented: Any? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        item.representedObject = represented
        return item
    }

    private func infoItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        // The menu only exists once Focus is installed (see `refresh`).
        if let status = status {
            menu.addItem(infoItem(status.headline))
            menu.addItem(infoItem(status.detail))
        } else {
            menu.addItem(infoItem("Settings could not be read"))
        }
        menu.addItem(.separator())
        // Only the actions that would change something right now (Status.actions).
        for action in status?.actions ?? [] {
            switch action {
            case .blockEverything:
                menu.addItem(actionItem(action.title, #selector(turnOn(_:))))
            case .takeBreak:
                let breakItem = NSMenuItem(title: action.title, action: nil, keyEquivalent: "")
                let breakMenu = NSMenu()
                for duration in BreakSettings.menuChoices {
                    breakMenu.addItem(actionItem("For \(duration)…", #selector(takeBreak(_:)), represented: duration))
                }
                breakItem.submenu = breakMenu
                menu.addItem(breakItem)
            case .turnOff:
                menu.addItem(actionItem(action.title, #selector(turnOff(_:))))
            case .endBreak, .turnBackOn, .backToSchedule:
                menu.addItem(actionItem(action.title, #selector(followSchedule(_:))))
            }
        }
        menu.addItem(.separator())
        if case .needsUpdate = setup {
            menu.addItem(actionItem("Update…", #selector(showSetup(_:))))
        }
        menu.addItem(actionItem("Settings…", #selector(openSettings(_:)), key: ","))
        menu.addItem(.separator())
        menu.addItem(actionItem("Uninstall…", #selector(uninstall(_:))))
        menu.addItem(actionItem("Quit Focus", #selector(quit(_:)), key: "q"))
    }

    // MARK: changing things (always through the admin prompt)

    /// Run a root action in the background, refresh, then report the outcome.
    /// A failure shows an alert; cancelling the password prompt shows nothing.
    private func runAsRoot(_ action: RootAction, failureTitle: String,
                           completion: ((AdminPrompt.Outcome) -> Void)? = nil) {
        // One password prompt at a time: a second click while one is up is ignored.
        guard !rootActionInFlight else {
            NSSound.beep()
            completion?(.cancelled)
            return
        }
        rootActionInFlight = true
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Privileged.run(action)
            DispatchQueue.main.async { [weak self] in
                self?.rootActionInFlight = false
                self?.refresh()
                if case .failed(let message) = outcome { showAlert(failureTitle, message) }
                completion?(outcome)
            }
        }
    }

    /// Run the typing challenge; `then` is called only if every step was passed.
    private func runChallenge(title: String, stages: [Challenge.Stage], then: @escaping () -> Void) {
        guard !rootActionInFlight else {  // a password prompt is already up
            NSSound.beep()
            return
        }
        if let open = challenge {  // one challenge at a time
            open.bringToFront()
            showAlert("A challenge is already open",
                      "Finish or cancel the challenge that is already open, then try again.")
            return
        }
        // No steps means nothing to pass, so nothing is allowed through here.
        guard let session = ChallengeSession(stages: stages) else { return }
        challenge = ChallengeWindowController(title: title, session: session) { [weak self] passed in
            guard let self = self else { return }
            self.challenge = nil
            guard passed else { return }
            // A password prompt opened while the challenge was up would make
            // `then` do nothing; say so rather than waste the typing silently.
            if self.rootActionInFlight {
                showAlert("Another change is waiting for your password",
                          "Finish or cancel that password prompt, then try again.")
            } else {
                then()
            }
        }
        challenge?.show()
    }

    /// Unblocking is the direction that must stay hard: the full challenge
    /// first, then the admin prompt.
    private func unblock(duration: String?) {
        runChallenge(title: "Unblock", stages: Challenge.unblockStages) { [weak self] in
            self?.runAsRoot(.off(duration: duration), failureTitle: "Could not unblock")
        }
    }

    // Blocking needs no challenge, only the admin prompt.
    @objc private func turnOn(_ sender: Any?) { runAsRoot(.on, failureTitle: "Could not block") }
    /// Drop whatever was switched by hand (a break, "turn off", "block
    /// everything") and let the schedule decide again. The menu calls it End
    /// Break Now, Turn Blocking Back On or Go Back to the Schedule.
    /// Usually this blocks more or the same. But dropping a manual "on" when
    /// the schedule alone would block less is an unblock, and gets the full
    /// challenge (the rule is `Challenge.followScheduleStages`).
    @objc private func followSchedule(_ sender: Any?) {
        let follow: () -> Void = { [weak self] in
            self?.runAsRoot(.auto, failureTitle: "Could not switch to the schedule")
        }
        let stages = Challenge.followScheduleStages(paths: .production)
        if stages.isEmpty { follow() } else { runChallenge(title: "Follow Schedule", stages: stages, then: follow) }
    }
    @objc private func turnOff(_ sender: Any?) { unblock(duration: nil) }
    @objc private func takeBreak(_ sender: NSMenuItem) {
        guard let duration = sender.representedObject as? String else { return }
        unblock(duration: duration)
    }

    @objc private func openSettings(_ sender: Any?) {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(
                runChallenge: { [weak self] title, stages, then in
                    self?.runChallenge(title: title, stages: stages, then: then)
                },
                runAsRoot: { [weak self] action, completion in
                    self?.runAsRoot(action, failureTitle: "Could not save settings", completion: completion)
                })
        }
        settingsWindow?.show()
    }

    // MARK: setup, uninstall, quit

    @objc private func showSetup(_ sender: Any? = nil) {
        setupWindow = setupWindow ?? SetupWindowController(
            install: { [weak self] completion in
                self?.runAsRoot(.install, failureTitle: "Could not finish setup") { outcome in
                    if outcome == .done { self?.startAtLogin() }
                    completion(outcome)
                }
            },
            closed: { [weak self] in
                // Not installed and the setup window is gone: nothing is left
                // to show, so do not linger in the background.
                if self?.setup.isInstalled != true { NSApp.terminate(nil) }
            })
        setupWindow?.show(for: setup, inApplications: Privileged.isInApplications)
    }

    @objc private func uninstall(_ sender: Any?) {
        runChallenge(title: "Uninstall Focus", stages: Challenge.unblockStages) { [weak self] in
            self?.runAsRoot(.uninstall, failureTitle: "Could not uninstall") { outcome in
                guard outcome == .done else { return }
                LoginAgent.remove(plistPath: LoginAgent.plistPath())
                showAlert("Focus has been uninstalled",
                          "All sites are unblocked and the background helper and your settings are gone. "
                          + "You can now drag Focus from Applications to the Trash.")
                NSApp.terminate(nil)
            }
        }
    }

    @objc private func quit(_ sender: Any?) {
        guard setup.isInstalled else {  // only the setup window is up; nothing to explain
            NSApp.terminate(nil)
            return
        }
        let text = "Blocking stays active while Focus is quit — only the menu-bar icon goes away. "
            + "To get it back, open Focus from your Applications folder."
        if showAlert("Quit Focus?", text, buttons: ["Quit", "Cancel"]) {
            NSApp.terminate(nil)
        }
    }
}
