import Foundation

/// Install and remove the root LaunchDaemon that runs `focus-helper tick`
/// every minute.
///
/// Security: launchd runs the plist's program as root at every boot and every
/// tick, so that program must live where no ordinary user can replace it.
/// `install` therefore copies the helper into the root-owned /Library/focus/bin
/// and points the plist at that copy, never at the app bundle it came from.
public enum Service {
    // ---- plist ---------------------------------------------------------------

    public static func renderPlist(paths: Paths) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(xmlEscape(Paths.launchdLabel))</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(xmlEscape(paths.helperFile))</string>
                <string>tick</string>
            </array>
            <key>StartInterval</key>
            <integer>60</integer>
            <key>RunAtLoad</key>
            <true/>
            <key>StandardOutPath</key>
            <string>\(xmlEscape(paths.daemonOutLog))</string>
            <key>StandardErrorPath</key>
            <string>\(xmlEscape(paths.daemonErrLog))</string>
            <key>ProcessType</key>
            <string>Background</string>
        </dict>
        </plist>

        """
    }

    static func xmlEscape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// The helper recorded in the installed daemon plist, or nil if focus is
    /// not installed or anything about it cannot be trusted.
    ///
    /// The app uses this to decide what it may run through the admin prompt:
    /// only a helper that is a real root-owned file, in root-owned directories,
    /// named by a root-owned plist. Code an ordinary user could have replaced
    /// is never returned.
    public static func installedHelperPath(plist: String, trust: Trust = .root) -> String? {
        guard let root = daemonPlist(plist, trust: trust),
              let arguments = root["ProgramArguments"] as? [String],
              arguments.count == 2, arguments[1] == "tick" else {
            return nil
        }
        let helper = arguments[0]
        return isTrustedFile(helper, trust: trust) ? helper : nil
    }

    /// True if a trusted LaunchDaemon plist with Focus's label is in place,
    /// whatever it runs. With no usable helper (`installedHelperPath` is nil)
    /// this means an older Focus, such as the Python version, is installed
    /// and may be blocking sites right now.
    public static func hasDaemonPlist(plist: String, trust: Trust = .root) -> Bool {
        daemonPlist(plist, trust: trust) != nil
    }

    /// The contents of the daemon plist, if it is a trusted file carrying Focus's label.
    private static func daemonPlist(_ plist: String, trust: Trust) -> [String: Any]? {
        guard isTrustedFile(plist, trust: trust),
              let data = FileManager.default.contents(atPath: plist),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any],
              root["Label"] as? String == Paths.launchdLabel else {
            return nil
        }
        return root
    }

    /// A regular file (not a symlink) that passes `FileSafety.checkSecure`.
    private static func isTrustedFile(_ path: String, trust: Trust) -> Bool {
        guard let info = try? FileSafety.fileInfo(path), FileSafety.isRegularFile(info) else {
            return false
        }
        return (try? FileSafety.checkSecure(path, trust: trust)) != nil
    }

    // ---- install -------------------------------------------------------------

    private static let bootstrapAttempts = 5

    /// Install or upgrade. Must run as root. Safe to run again at any time.
    public static func install(paths: Paths, system: System) throws {
        try FileSafety.ensureDirs(paths, trust: system.trust)
        let plistDir = (paths.plistFile as NSString).deletingLastPathComponent
        try FileSafety.checkSecure(plistDir, trust: system.trust)

        try copyHelper(from: system.executablePath, to: paths.helperFile)

        if try FileSafety.fileInfo(paths.configFile) == nil {
            try Config.firstInstall.save(path: paths.configFile)
        }

        try FileSafety.atomicWrite(paths.plistFile, Data(renderPlist(paths: paths).utf8), mode: 0o644)

        // The old Python engine lived here; nothing uses it any more.
        try removeWithoutFollowing(paths.legacyLibDir)

        // Reload: bootout fails harmlessly when the daemon was not loaded.
        // launchd can take a moment to finish unloading the old daemon, and
        // refuses to load the new one until it has, so try a few times.
        _ = system.launchctl(["bootout", "system", paths.plistFile])
        var status: Int32 = 0
        for attempt in 1...bootstrapAttempts {
            status = system.launchctl(["bootstrap", "system", paths.plistFile])
            if status == 0 || attempt == bootstrapAttempts { break }
            system.pause(1)
        }
        guard status == 0 else {
            throw FocusError.io("launchctl could not load the daemon (exit status \(status))")
        }
        system.log("Installed daemon -> \(paths.plistFile)")
    }

    /// Copy the running executable to the root-owned helper path (mode 0755).
    /// Written to a new file and renamed into place, so a helper that is
    /// running right now is never modified underneath itself.
    private static func copyHelper(from source: String, to destination: String) throws {
        var sourceInfo = stat()
        guard stat(source, &sourceInfo) == 0 else {
            throw FocusError.io("cannot find the running helper at \(source)")
        }
        if let existing = try FileSafety.fileInfo(destination),
           existing.st_dev == sourceInfo.st_dev, existing.st_ino == sourceInfo.st_ino {
            return  // install was run from the installed helper itself
        }
        guard let data = FileManager.default.contents(atPath: source) else {
            throw FocusError.io("cannot read the running helper at \(source)")
        }
        try FileSafety.atomicWrite(destination, data, mode: 0o755)
    }

    // ---- uninstall -----------------------------------------------------------

    /// Unblock all sites, stop the daemon, remove its plist and clear any
    /// override. The hosts file comes first: if it cannot be cleaned, the
    /// daemon is left in place rather than leaving the Mac blocked with
    /// nothing installed to end it. With `purge`, also delete config, state, logs, the helper and
    /// the /Library/focus tree (if nothing else is in it). Must run as root.
    /// Returns the paths that were removed.
    @discardableResult
    public static func uninstall(paths: Paths, system: System, purge: Bool, now: Date = Date()) throws
        -> [String] {
        var removed: [String] = []

        try HostsFile(path: paths.hostsFile).unblock()

        _ = system.launchctl(["bootout", "system", paths.plistFile])
        if try removeWithoutFollowing(paths.plistFile) { removed.append(paths.plistFile) }

        let stateDirIsTrusted = (try? FileSafety.checkSecure(paths.stateDir, trust: system.trust)) != nil
        if stateDirIsTrusted, try FileSafety.fileInfo(paths.stateFile) != nil {
            var state = State.load(path: paths.stateFile)
            state.clearOverride(now: now)
            try state.save(path: paths.stateFile)
        }
        system.flushDNS()

        if purge {
            removed += try purgeFiles(paths: paths, trust: system.trust)
        }
        return removed
    }

    /// Delete everything focus created under its base directory. Refuses to
    /// start if any of its directories is a symlink or untrusted, so root is
    /// never steered into deleting files somewhere else.
    private static func purgeFiles(paths: Paths, trust: Trust) throws -> [String] {
        let dirs = [paths.configDir, paths.stateDir, paths.helperDir]
        for dir in dirs + [paths.baseDir] {
            try FileSafety.checkSecure(dir, trust: trust)
        }
        var removed: [String] = []
        let files = [paths.configFile, paths.stateFile, paths.lockFile, paths.logFile, paths.daemonOutLog,
                     paths.daemonErrLog, paths.helperFile, paths.legacyLibDir]
        for path in files where try removeWithoutFollowing(path) {
            removed.append(path)
        }
        // rmdir only removes a directory that is empty.
        for dir in dirs + [paths.baseDir] where rmdir(dir) == 0 {
            removed.append(dir)
        }
        return removed
    }

    /// Delete a file, symlink or directory tree. A symlink is removed itself;
    /// its target is never touched. Returns false if nothing was there.
    @discardableResult
    private static func removeWithoutFollowing(_ path: String) throws -> Bool {
        guard let info = try FileSafety.fileInfo(path) else { return false }
        if FileSafety.isDirectory(info) {
            do {
                try FileManager.default.removeItem(atPath: path)
            } catch {
                throw FocusError.io("cannot remove \(path): \(error.localizedDescription)")
            }
        } else if unlink(path) != 0 {
            throw FocusError.io("cannot remove \(path): \(String(cString: strerror(errno)))")
        }
        return true
    }
}
