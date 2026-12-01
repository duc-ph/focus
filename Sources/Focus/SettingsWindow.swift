import AppKit
import FocusCore

/// The Settings form. It reads the current settings directly (they are
/// world-readable) and saves by writing a private draft file that the root
/// helper validates and imports through the admin prompt.
final class SettingsWindowController: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSTextViewDelegate {
    typealias RunChallenge = (_ title: String, _ stages: [Challenge.Stage], _ then: @escaping () -> Void) -> Void
    typealias RunAsRoot = (_ action: RootAction, _ completion: @escaping (AdminPrompt.Outcome) -> Void) -> Void

    private let runChallenge: RunChallenge
    private let runAsRoot: RunAsRoot
    private var window: NSWindow?
    /// The settings as last read from disk; fields the form does not show
    /// are carried over unchanged when saving.
    private var loaded = Config()
    /// What the form showed when it opened; Save is enabled only once the
    /// form says something different.
    private var shown = Config()
    private let saveButton = NSButton(title: "Save", target: nil, action: nil)

    private let startField = NSTextField(string: "09:00")
    private let endField = NSTextField(string: "18:00")
    private var dayChecks: [NSButton] = []
    private let blocklistView = NSTextView()
    private let alwaysView = NSTextView()
    private let statusLabel = NSTextField(labelWithString: "")

    private let dayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    init(runChallenge: @escaping RunChallenge, runAsRoot: @escaping RunAsRoot) {
        self.runChallenge = runChallenge
        self.runAsRoot = runAsRoot
        super.init()
    }

    func show() {
        if window == nil { buildWindow() }
        // Re-opening Focus while this window is already up must not throw
        // away what the user has typed.
        if window?.isVisible != true {
            loadConfig()
            window?.center()
        }
        present(window)
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { updateActivationPolicy() }
    }

    // MARK: layout

    /// Every row is this wide, so the window is exactly as big as its content.
    private static let rowWidth: CGFloat = 420

    private func sectionTitle(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        return label
    }

    private func note(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func makeTextArea(_ view: NSTextView, height: CGFloat) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = view
        view.isEditable = true
        view.isRichText = false
        view.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.autoresizingMask = [.width]
        view.delegate = self
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: SettingsWindowController.rowWidth).isActive = true
        return scroll
    }

    private func buildWindow() {
        for field in [startField, endField] {
            field.alignment = .center
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant: 64).isActive = true
        }
        let hours = NSStackView(views: [startField, NSTextField(labelWithString: "to"), endField])
        hours.spacing = 8

        dayChecks = dayNames.map {
            NSButton(checkboxWithTitle: $0, target: self, action: #selector(formChanged(_:)))
        }
        let days = NSStackView(views: dayChecks)
        days.spacing = 8

        let scheduled = makeTextArea(blocklistView, height: 96)
        let always = makeTextArea(alwaysView, height: 176)

        statusLabel.textColor = .systemRed
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 3
        statusLabel.preferredMaxLayoutWidth = SettingsWindowController.rowWidth
        statusLabel.isHidden = true

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"  // Esc
        saveButton.target = self
        saveButton.action = #selector(save(_:))
        saveButton.keyEquivalent = "\r"  // Return
        let buttons = NSStackView(views: [NSView(), cancel, saveButton])
        buttons.spacing = 10
        buttons.widthAnchor.constraint(equalToConstant: SettingsWindowController.rowWidth).isActive = true

        let titles = ["Work hours", "Blocked during work hours", "Always blocked"].map(sectionTitle)
        let content = NSStackView(views: [
            titles[0], hours, days,
            titles[1], note("A break opens these."), scheduled,
            titles[2], note("At any hour. A break still opens these."), always,
            statusLabel,
            buttons,
        ])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        // Titles sit close to what they describe; sections stand apart.
        content.setCustomSpacing(2, after: titles[1])
        content.setCustomSpacing(2, after: titles[2])
        content.setCustomSpacing(22, after: days)
        content.setCustomSpacing(22, after: scheduled)
        content.setCustomSpacing(16, after: always)
        content.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        content.widthAnchor.constraint(equalToConstant: SettingsWindowController.rowWidth + 40).isActive = true

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Focus Settings"
        window.delegate = self
        window.contentView = content
        window.isReleasedWhenClosed = false
        self.window = window
    }

    /// Show a problem above the buttons (or clear it), keeping the window fitted.
    private func setStatus(_ text: String) {
        statusLabel.stringValue = text
        statusLabel.isHidden = text.isEmpty
        if let window = window, let content = window.contentView {
            content.layoutSubtreeIfNeeded()
            window.setContentSize(content.fittingSize)
        }
    }

    // MARK: load / save

    private func loadConfig() {
        setStatus("")
        do {
            loaded = try Config.load(path: Paths.production.configFile)
        } catch {
            loaded = Config()
            setStatus("The saved settings could not be read, so the defaults are shown.")
        }
        startField.stringValue = loaded.schedule.workStart
        endField.stringValue = loaded.schedule.workEnd
        for (index, check) in dayChecks.enumerated() {
            check.state = loaded.schedule.days.contains(index) ? .on : .off
        }
        blocklistView.string = Sites.names(loaded.blocklist).joined(separator: "\n")
        alwaysView.string = Sites.names(loaded.alwaysBlocklist).joined(separator: "\n")
        shown = edited()
        saveButton.isEnabled = false
    }

    // Any edit to the form ends up here.
    @objc private func formChanged(_ sender: Any?) { saveButton.isEnabled = edited() != shown }
    func controlTextDidChange(_ obj: Notification) { formChanged(nil) }
    func textDidChange(_ notification: Notification) { formChanged(nil) }

    /// One site name per line; a pasted web address is reduced to its name.
    private func sites(in view: NSTextView) -> [String] {
        Sites.names(view.string.components(separatedBy: .newlines))
    }

    /// The settings as the form now shows them.
    private func edited() -> Config {
        var config = loaded
        config.schedule.workStart = startField.stringValue.trimmingCharacters(in: .whitespaces)
        config.schedule.workEnd = endField.stringValue.trimmingCharacters(in: .whitespaces)
        config.schedule.days = dayChecks.enumerated().compactMap { $0.element.state == .on ? $0.offset : nil }
        config.blocklist = sites(in: blocklistView)
        config.alwaysBlocklist = sites(in: alwaysView)
        return config
    }

    @objc private func cancel(_ sender: Any?) { window?.close() }

    @objc private func save(_ sender: Any?) {
        let config = edited()
        do {
            try config.validate()  // show mistakes before asking for any typing
        } catch {
            setStatus((error as? FocusError)?.message ?? "Check your entries.")
            return
        }
        setStatus("")

        // A change that blocks less needs the full challenge; see Challenge.settingsStages.
        let stages = Challenge.settingsStages(from: loaded, to: config)
        if stages.isEmpty {
            importConfig(config)
        } else {
            runChallenge("Confirm settings change", stages) { [weak self] in self?.importConfig(config) }
        }
    }

    private func importConfig(_ config: Config) {
        // The draft is private to this user (mode 0600), and the helper only
        // accepts a file whose contents still have this digest.
        guard let draft = try? ConfigDraft.write(config) else {
            setStatus("Could not prepare the settings for saving.")
            return
        }
        runAsRoot(.importConfig(file: draft.path, sha256: draft.sha256)) { [weak self] outcome in
            unlink(draft.path)
            if outcome == .done { self?.window?.close() }
        }
    }
}
