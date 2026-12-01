import Foundation

/// Everything the app is allowed to do as root.
public enum RootAction: Equatable {
    case on
    case off(duration: String?)
    case auto
    /// `sha256` is the digest of the exact bytes the app wrote to `file`; the
    /// helper refuses the file if it no longer matches.
    case importConfig(file: String, sha256: String)
    case uninstall  // always with --purge
    case install    // first install or upgrade
}

/// The macOS admin-password prompt (`osascript … with administrator
/// privileges`). This file decides *what* may be run as root and how the
/// command is written; the app only launches osascript with the result.
public enum AdminPrompt {
    public enum Outcome: Equatable {
        case done
        case cancelled        // the user dismissed the password prompt
        case failed(String)   // a message to show
    }

    /// The program and arguments to run as root for `action`, or nil if it
    /// must not be run at all.
    ///
    /// Security rule (see SECURITY.md): everyday actions run only the
    /// installed, root-owned helper (`Service.installedHelperPath`), never
    /// the copy inside the app bundle, which an ordinary user can replace.
    /// The one exception is `install`, which runs the bundled helper with the
    /// single argument "install", and only from /Applications.
    public static func commandLine(_ action: RootAction, installedHelper: String?,
                                   bundledHelper: String) -> [String]? {
        if action == .install {
            return AppLocation.isInApplications(bundledHelper) ? [bundledHelper, "install"] : nil
        }
        guard let helper = installedHelper else { return nil }
        switch action {
        case .on: return [helper, "on"]
        case .off(let duration): return [helper, "off"] + (duration.map { ["--for", $0] } ?? [])
        case .auto: return [helper, "auto"]
        case .importConfig(let file, let sha256): return [helper, "import-config", file, "--sha256", sha256]
        case .uninstall: return [helper, "uninstall", "--purge"]
        case .install: return nil  // handled above
        }
    }

    /// The AppleScript that runs `commandLine` as root. Every argument is
    /// single-quoted for the shell, then the whole line is escaped for
    /// AppleScript, so no argument can be read as shell or script syntax.
    public static func appleScript(commandLine: [String]) -> String {
        let shell = commandLine
            .map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            .joined(separator: " ")
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with administrator privileges"
    }

    /// Turn osascript's exit status and error output into an outcome.
    public static func outcome(exitStatus: Int32, errorOutput: String) -> Outcome {
        if exitStatus == 0 { return .done }
        if errorOutput.contains("User canceled") || errorOutput.contains("-128") { return .cancelled }
        if let marker = errorOutput.range(of: HelperCLI.errorPrefix) {
            let line = errorOutput[marker.upperBound...].components(separatedBy: "\n").first ?? ""
            let message = withoutExitStatus(line)
            if !message.isEmpty { return .failed(message) }
        }
        return .failed("The action did not complete.")
    }

    /// osascript adds the helper's exit status to its error line, e.g.
    /// "file too large (1)". Drop that trailing " (number)".
    private static func withoutExitStatus(_ line: String) -> String {
        guard line.hasSuffix(")"), let open = line.range(of: " (", options: .backwards) else { return line }
        let number = line[open.upperBound...].dropLast()
        guard !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return line }
        return String(line[..<open.lowerBound])
    }

    // ---- running it ---------------------------------------------------------------

    /// The environment osascript is started with: a fixed PATH plus the few
    /// variables that say who the user is, copied from `inherited` when set.
    /// Nothing else the app happened to be started with is passed on.
    public static func environment(from inherited: [String: String]) -> [String: String] {
        var environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        for name in ["HOME", "USER", "LOGNAME", "TMPDIR", "__CF_USER_TEXT_ENCODING"] {
            environment[name] = inherited[name]
        }
        return environment
    }

    public static let notSetUpMessage =
        "Focus is not set up yet. Choose \"Finish setup…\" from the Focus menu first."
    public static let notInApplicationsMessage =
        "Move Focus to your Applications folder first, then open it from there."

    public typealias Launcher =
        (_ program: String, _ arguments: [String], _ environment: [String: String]) -> Subprocess.Result

    /// Run `action` as root through the macOS admin-password prompt and wait
    /// for it. Blocks while the prompt is up, so call it off the main thread.
    /// The password is typed into macOS's own dialog and never reaches Focus.
    ///
    /// The installed helper is looked up fresh every time: only a root-owned
    /// helper named by the root-owned daemon plist is ever run as root.
    /// `launch` starts osascript; tests replace it.
    public static func run(_ action: RootAction, bundledHelper: String,
                           plist: String = Paths.production.plistFile, trust: Trust = .root,
                           environment: [String: String] = ProcessInfo.processInfo.environment,
                           launch: Launcher = Subprocess.run) -> Outcome {
        let installed = Service.installedHelperPath(plist: plist, trust: trust)
        guard let commandLine = commandLine(action, installedHelper: installed,
                                            bundledHelper: bundledHelper) else {
            return .failed(action == .install ? notInApplicationsMessage : notSetUpMessage)
        }
        let result = launch("/usr/bin/osascript", ["-e", appleScript(commandLine: commandLine)],
                            AdminPrompt.environment(from: environment))
        return outcome(exitStatus: result.status, errorOutput: result.errorOutput)
    }
}
