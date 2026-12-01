import FocusCore
import Foundation

/// Running the root helper. What may be run, and how, is decided and tested
/// in FocusCore (`AdminPrompt.run`); this file only says where this copy of
/// the app and its bundled helper are.
enum Privileged {
    /// The app's own program file, e.g. /Applications/Focus.app/Contents/MacOS/Focus.
    static let appExecutable = runningExecutablePath()

    /// The helper shipped inside the app bundle, next to the app's program.
    /// Only ever run as root with the single argument "install".
    static var bundledHelper: String {
        (appExecutable as NSString).deletingLastPathComponent + "/focus-helper"
    }

    static var isInApplications: Bool { AppLocation.isInApplications(appExecutable) }

    /// Run `action` as root through the macOS admin-password prompt. Blocks
    /// while the prompt is up, so call it off the main thread.
    static func run(_ action: RootAction) -> AdminPrompt.Outcome {
        AdminPrompt.run(action, bundledHelper: bundledHelper)
    }
}
