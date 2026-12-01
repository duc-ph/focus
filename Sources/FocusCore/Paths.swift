import Foundation

/// Every filesystem location focus uses. Production code uses
/// `Paths.production`; tests build one that points into a temp directory.
/// There are deliberately no environment-variable overrides.
public struct Paths: Equatable {
    public static let launchdLabel = "com.ducpham.focus.daemon"

    public static let production = Paths(
        baseDir: "/Library/focus",
        hostsFile: "/etc/hosts",
        plistFile: "/Library/LaunchDaemons/\(launchdLabel).plist")

    /// Root-owned tree holding config, state, logs and the helper.
    public var baseDir: String
    public var hostsFile: String
    /// The LaunchDaemon plist that runs `focus-helper tick` every minute.
    public var plistFile: String

    public init(baseDir: String, hostsFile: String, plistFile: String) {
        self.baseDir = baseDir
        self.hostsFile = hostsFile
        self.plistFile = plistFile
    }

    public var configDir: String { baseDir + "/etc" }
    public var configFile: String { configDir + "/config.json" }
    public var stateDir: String { baseDir + "/var" }
    public var stateFile: String { stateDir + "/state.json" }
    /// Held (flock) by the helper while it changes anything, so the
    /// once-a-minute pass and a menu command never overwrite each other.
    public var lockFile: String { stateDir + "/focus.lock" }
    public var logDir: String { stateDir }
    public var logFile: String { logDir + "/focus.log" }
    public var daemonOutLog: String { logDir + "/daemon.out.log" }
    public var daemonErrLog: String { logDir + "/daemon.err.log" }
    public var helperDir: String { baseDir + "/bin" }
    /// The root-owned copy of the helper that launchd and the app run as root.
    public var helperFile: String { helperDir + "/focus-helper" }
    /// Where the old Python engine was vendored; removed on install.
    public var legacyLibDir: String { baseDir + "/lib" }
}
