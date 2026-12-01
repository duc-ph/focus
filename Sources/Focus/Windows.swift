import AppKit

/// Menu-bar apps have no Dock icon, and that also keeps their windows from
/// taking the keyboard. Show the Dock icon while any window is open.
func updateActivationPolicy() {
    let hasWindow = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
    NSApp.setActivationPolicy(hasWindow ? .regular : .accessory)
}

/// Bring `window` to the front and give it the keyboard.
func present(_ window: NSWindow?) {
    NSApp.setActivationPolicy(.regular)
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
}

/// Show a simple message. Returns true if the first button was chosen.
@discardableResult
func showAlert(_ title: String, _ text: String, buttons: [String] = ["OK"]) -> Bool {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    for button in buttons { alert.addButton(withTitle: button) }
    NSApp.activate(ignoringOtherApps: true)
    let choseFirst = alert.runModal() == .alertFirstButtonReturn
    // The alert counted as an open window while it was up; if it was the
    // last one, the Dock icon must go again.
    updateActivationPolicy()
    return choseFirst
}
