// Focus — the menu-bar app. It is the only thing the user ever sees.
//
// It holds no blocking logic. It reads the current state with FocusCore
// (no privileges needed), and every change goes through the macOS
// admin-password prompt to the root helper (see Privileged.swift). The typing
// challenge that makes unblocking deliberately hard runs in a window here.
//
// It is a menu-bar-only app (LSUIElement): no Dock icon unless a window is open.
import AppKit
import FocusCore

/// Sent by a second copy of the app to the one already running, which then
/// opens its window. Opening Focus again would otherwise appear to do nothing.
let reopenNotification = Notification.Name("com.ducpham.focus.menubar.reopen")

// Only one copy may run: the login agent and a manual launch must not give
// two menu-bar icons. A second copy asks the first to show its window, then exits.
if let bundleID = Bundle.main.bundleIdentifier {
    let me = ProcessInfo.processInfo.processIdentifier
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .filter { $0.processIdentifier != me }
    if !others.isEmpty {
        // An older Focus (for example the one from before an upgrade) does
        // not know how to show its window when asked, so opening this copy
        // would seem to do nothing. Say what to do instead.
        let myPath = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let allThisCopy = others.allSatisfy { other in
            let bundle = other.bundleURL?.resolvingSymlinksInPath()
            let version = bundle.flatMap { Bundle(url: $0) }?
                .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            return AppLocation.isSameCopy(runningPath: bundle?.path, runningVersion: version,
                                          path: myPath, version: focusVersion)
        }
        // The app was replaced while the old one kept running: what is on
        // screen is the previous build, still in memory. Close it and carry
        // on as the only copy, so the user sees the app they just installed.
        let placed = Bundle.main.executablePath.flatMap(AppLocation.placedAt)
        let leftovers = others.filter { AppLocation.isLeftover(launched: $0.launchDate, placed: placed) }
        var replaced = false
        if allThisCopy, leftovers.count == others.count {
            leftovers.forEach { $0.terminate() }
            let deadline = Date() + 5
            while Date() < deadline, !leftovers.allSatisfy({ $0.isTerminated }) {
                RunLoop.current.run(until: Date() + 0.1)
            }
            replaced = leftovers.allSatisfy { $0.isTerminated }
        }
        if !replaced {
            if allThisCopy, leftovers.isEmpty {
                DistributedNotificationCenter.default().postNotificationName(
                    reopenNotification, object: nil, userInfo: nil, deliverImmediately: true)
            } else {
                NSApplication.shared.setActivationPolicy(.accessory)
                showAlert("An older Focus is still running",
                          "Quit it from the menu bar (lock icon → Quit), then open Focus again.")
            }
            exit(0)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)  // no Dock icon; menu-bar only
let delegate = AppDelegate()
app.delegate = delegate
app.run()
