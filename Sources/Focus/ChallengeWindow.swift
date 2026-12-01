import AppKit
import FocusCore

/// A text box that refuses paste and drag-and-drop, so the user has to type.
/// `allowPaste` turns pasting back on for the free-text purpose step.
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

/// The typing challenge window. It only shows the session's current step
/// and passes on what the user does; every rule (the steps, what may be
/// typed, when Continue works, when it is passed) is in
/// FocusCore.ChallengeSession. The completion gets `true` only if the session
/// was passed; Cancel or closing the window gives `false`.
final class ChallengeWindowController: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private var session: ChallengeSession
    private let titleText: String
    private let completion: (Bool) -> Void
    private var finished = false

    private var window: NSWindow?
    private let promptLabel = NSTextField(wrappingLabelWithString: "")
    private let targetLabel = NSTextField(wrappingLabelWithString: "")
    private let input = NoPasteTextView()
    private let continueButton = NSButton(title: "Continue", target: nil, action: nil)

    init(title: String, session: ChallengeSession, completion: @escaping (Bool) -> Void) {
        self.titleText = title
        self.session = session
        self.completion = completion
        super.init()
    }

    func show() {
        buildWindow()
        presentStage()
        window?.center()
        present(window)
    }

    func bringToFront() { present(window) }

    private func buildWindow() {
        promptLabel.font = NSFont.systemFont(ofSize: 13)

        targetLabel.isSelectable = false  // the text to type cannot be selected or copied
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

        // No automatic substitutions: what is typed must match the target exactly.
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


        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelTapped(_:)))
        cancel.keyEquivalent = "\u{1b}"
        continueButton.target = self
        continueButton.action = #selector(continueTapped(_:))
        continueButton.isEnabled = false
        let buttons = NSStackView(views: [NSView(), cancel, continueButton])
        buttons.spacing = 10

        let content = NSStackView(views: [promptLabel, targetBox, scroll, buttons])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        promptLabel.widthAnchor.constraint(equalToConstant: 440).isActive = true
        targetBox.widthAnchor.constraint(equalToConstant: 440).isActive = true
        buttons.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -40).isActive = true

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = titleText
        window.delegate = self
        window.contentView = content
        window.isReleasedWhenClosed = false
        self.window = window
    }

    /// Show the session's current step with an empty typing box.
    private func presentStage() {
        let step = session.current
        input.string = ""
        session.typed = ""
        input.allowPaste = step.allowsPaste
        promptLabel.stringValue = step.prompt
        targetLabel.stringValue = step.target ?? " "
        continueButton.isEnabled = session.canContinue
        window?.makeFirstResponder(input)
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                  replacementString: String?) -> Bool {
        guard let replacement = replacementString else { return true }  // attributes only, no text change
        session.typed = textView.string
        if session.allowsEdit(range: affectedCharRange, replacement: replacement) { return true }
        NSSound.beep()
        return false
    }

    func textDidChange(_ notification: Notification) {
        session.typed = input.string
        continueButton.isEnabled = session.canContinue
    }

    @objc private func continueTapped(_ sender: Any?) {
        session.typed = input.string
        switch session.advance() {
        case .refused: continueButton.isEnabled = false
        case .next: presentStage()
        case .passed: finish(true)
        }
    }

    @objc private func cancelTapped(_ sender: Any?) { finish(false) }

    func windowWillClose(_ notification: Notification) {
        if !finished { finish(false) }
        DispatchQueue.main.async { updateActivationPolicy() }
    }

    private func finish(_ passed: Bool) {
        guard !finished else { return }
        finished = true
        window?.close()
        completion(passed && session.isPassed)  // last: the owner may let go of this object here
    }
}
