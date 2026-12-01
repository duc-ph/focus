import Foundation

/// Whether the root helper is installed and matches this copy of the app.
public enum SetupState: Equatable {
    /// Nothing is installed: the app offers "Finish setup…".
    case notInstalled
    /// The daemon of an older Focus (the Python version) is installed and may
    /// be blocking sites, but there is no helper this app can use. The app
    /// offers "Finish setup…" too, worded as an upgrade that keeps the settings.
    case olderDaemon
    /// A trusted helper of a different version: the app offers "Update…".
    case needsUpdate(helper: String)
    case ready(helper: String)

    /// True if there is a helper the app can run through the admin prompt.
    public var isInstalled: Bool {
        switch self {
        case .notInstalled, .olderDaemon: return false
        case .needsUpdate, .ready: return true
        }
    }
}

public enum Setup {
    /// Work out the setup state. `versionOutput` runs `<helper> --version`
    /// (without privileges) and returns what it printed; it is only ever
    /// called with a helper that passed the root-ownership checks.
    public static func state(plist: String, trust: Trust = .root, appVersion: String = focusVersion,
                             versionOutput: (_ helper: String) -> String?) -> SetupState {
        guard let helper = Service.installedHelperPath(plist: plist, trust: trust) else {
            return Service.hasDaemonPlist(plist: plist, trust: trust) ? .olderDaemon : .notInstalled
        }
        let installed = versionOutput(helper).flatMap(parseVersion)
        return installed == appVersion ? .ready(helper: helper) : .needsUpdate(helper: helper)
    }

    /// "focus 2.0.0" -> "2.0.0"; nil for anything else.
    public static func parseVersion(_ output: String) -> String? {
        let line = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix(HelperCLI.versionPrefix) else { return nil }
        let version = line.dropFirst(HelperCLI.versionPrefix.count)
        guard !version.isEmpty, !version.contains(where: { $0.isWhitespace }) else { return nil }
        return String(version)
    }
}

/// Remembers what `<helper> --version` printed, so the app does not start
/// the helper again on every menu open. Asked again only when the helper
/// file changes (an update replaces it, which changes its modification time).
public final class VersionCache {
    private let run: (_ helper: String) -> String?
    private var remembered: (key: String, output: String)?

    /// By default runs the helper for real, as the current user.
    public init(run: @escaping (_ helper: String) -> String? = VersionCache.runHelper) {
        self.run = run
    }

    public func output(for helper: String) -> String? {
        guard let info = try? FileSafety.fileInfo(helper) else { return nil }
        let key = "\(helper)|\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
        if let remembered = remembered, remembered.key == key { return remembered.output }
        let output = run(helper)
        remembered = output.map { (key, $0) }  // a failure is not remembered
        return output
    }

    /// What `<helper> --version` prints; nil if it fails. No privileges, no prompt.
    public static func runHelper(_ helper: String) -> String? {
        let result = Subprocess.run(helper, ["--version"], environment: [:])
        return result.status == 0 ? result.output : nil
    }
}
