import AppKit
import FocusCore

/// The first-run window: says in plain words what installing does, and has
/// the Install (or Update) button. Also tells the user to move the app to
/// Applications when it was opened from somewhere else.
final class SetupWindowController: NSObject, NSWindowDelegate {
    private let install: (@escaping (AdminPrompt.Outcome) -> Void) -> Void
    private let closed: () -> Void
    private var window: NSWindow?
    private let heading = NSTextField(labelWithString: "")
    private let body = NSTextField(wrappingLabelWithString: "")
    private let closeButton = NSButton(title: "Not Now", target: nil, action: nil)
    private let installButton = NSButton(title: "Install", target: nil, action: nil)
    /// True from the click on Install until the installer has reported back.
    private var installing = false

    /// `install` runs the installer through the admin prompt and reports back.
    /// `closed` is called after the window has closed, however that happened.
    init(install: @escaping (@escaping (AdminPrompt.Outcome) -> Void) -> Void,
         closed: @escaping () -> Void) {
        self.install = install
        self.closed = closed
        super.init()
    }

    func show(for setup: SetupState, inApplications: Bool) {
        if window == nil { buildWindow() }
        installButton.isEnabled = !installing  // re-opening the window must not allow a second install
        if !inApplications {
            heading.stringValue = "Move Focus to Applications first"
            body.stringValue = """
                Focus is running from a temporary place (for example the downloaded disk image), \
                so it cannot be set up yet.

                1. Click OK. Focus closes.
                2. Drag Focus into your Applications folder.
                3. Open Focus from Applications.
                """
            installButton.isHidden = true
            closeButton.title = "OK"
        } else if setup == .olderDaemon {
            heading.stringValue = "Upgrade Focus"
            body.stringValue = """
                An older version of Focus is installed on this Mac and is still doing the blocking.

                Installing upgrades it to this version. Your settings (sites, work hours and days) \
                are kept, and blocking carries on.

                What happens when you click Install:

                • macOS asks for your password. Focus never sees it.
                • The old background program is replaced by a small helper in /Library/focus, which \
                checks once a minute whether sites should be blocked.

                Until you do this, this copy of Focus cannot change anything.
                """
            installButton.isHidden = false
            installButton.title = "Install"
            closeButton.title = "Not Now"
        } else if setup.isInstalled {
            heading.stringValue = "Update Focus"
            body.stringValue = """
                This copy of Focus is a different version from the background helper installed on this Mac.

                Updating replaces the helper with the one from this copy. Your settings and \
                the current block are kept.

                macOS will ask for your password. Focus never sees it.
                """
            installButton.isHidden = false
            installButton.title = "Update"
            closeButton.title = "Not Now"
        } else {
            heading.stringValue = "Finish setting up Focus"
            body.stringValue = """
                Focus blocks distracting websites during your work hours, and makes unblocking them \
                deliberately slow.

                To do that it installs a small background helper on this Mac. What happens when you click Install:

                • macOS asks for your password. Focus never sees it.
                • Blocking keeps working even when Focus is quit or the Mac restarts.

                If an older version of Focus was installed, your settings are kept. \
                You can remove everything later with Uninstall… in the Focus menu.
                """
            installButton.isHidden = false
            installButton.title = "Install"
            closeButton.title = "Not Now"
        }
        window?.center()
        present(window)
    }

    private func buildWindow() {
        heading.font = NSFont.boldSystemFont(ofSize: 15)
        body.font = NSFont.systemFont(ofSize: 13)
        body.widthAnchor.constraint(equalToConstant: 420).isActive = true

        closeButton.target = self
        closeButton.action = #selector(close(_:))
        closeButton.keyEquivalent = "\u{1b}"  // Esc
        installButton.target = self
        installButton.action = #selector(installTapped(_:))
        installButton.keyEquivalent = "\r"    // Return
        let buttons = NSStackView(views: [NSView(), closeButton, installButton])
        buttons.spacing = 10

        let content = NSStackView(views: [heading, body, buttons])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        content.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        buttons.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -40).isActive = true

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Focus"
        window.delegate = self
        window.contentView = content
        window.isReleasedWhenClosed = false
        self.window = window
    }

    @objc private func close(_ sender: Any?) { window?.close() }

    @objc private func installTapped(_ sender: Any?) {
        guard !installing else { return }
        installing = true
        installButton.isEnabled = false
        closeButton.isEnabled = false  // no closing (which may quit) while the installer runs
        install { [weak self] outcome in
            self?.installing = false
            self?.installButton.isEnabled = true
            self?.closeButton.isEnabled = true
            guard outcome == .done else { return }  // failures were already shown
            self?.window?.close()
            showAlert("Focus is ready",
                      "Look for the lock icon in the menu bar. Choose Settings… there to pick your "
                      + "work hours and the sites to block.")
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !installing }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [closed] in
            updateActivationPolicy()
            closed()
        }
    }
}
