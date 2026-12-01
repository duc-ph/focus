import Foundation

/// The seams between the engine and the operating system. Production code
/// uses `System.live(paths:)`; tests pass fakes so nothing real is touched.
public struct System {
    /// Which file owner root is willing to trust (root only, in production).
    public var trust: Trust
    /// Path of the running executable; `install` copies it to the helper path.
    public var executablePath: String
    /// Flush the DNS cache so hosts-file changes take effect immediately.
    public var flushDNS: () -> Void
    /// Run `/bin/launchctl` with these arguments; returns its exit status.
    public var launchctl: (_ arguments: [String]) -> Int32
    /// Wait this many seconds (used between launchctl retries).
    public var pause: (_ seconds: TimeInterval) -> Void
    /// Record one line in the log.
    public var log: (_ message: String) -> Void

    public init(trust: Trust, executablePath: String, flushDNS: @escaping () -> Void,
                launchctl: @escaping (_ arguments: [String]) -> Int32,
                pause: @escaping (_ seconds: TimeInterval) -> Void,
                log: @escaping (_ message: String) -> Void) {
        self.trust = trust
        self.executablePath = executablePath
        self.flushDNS = flushDNS
        self.launchctl = launchctl
        self.pause = pause
        self.log = log
    }

    /// The real thing. Every tool is called by absolute path with an empty
    /// environment, because this runs as root and must not consult $PATH.
    public static func live(paths: Paths) -> System {
        System(
            trust: .root,
            executablePath: runningExecutablePath(),
            flushDNS: {
                _ = run("/usr/bin/dscacheutil", ["-flushcache"])
                _ = run("/usr/bin/killall", ["-HUP", "mDNSResponder"])
            },
            launchctl: { run("/bin/launchctl", $0) },
            pause: { Thread.sleep(forTimeInterval: $0) },
            log: { message in
                let line = LocalTime.format(Date()).replacingOccurrences(of: "T", with: " ")
                    + " " + message + "\n"
                FileHandle.standardError.write(Data(line.utf8))
                if geteuid() == 0 { appendToFile(paths.logFile, line) }
            })
    }

    /// Run a program with an empty environment; returns its exit status,
    /// or -1 if it could not start.
    private static func run(_ program: String, _ arguments: [String]) -> Int32 {
        Subprocess.run(program, arguments, environment: [:]).status
    }

    /// Best-effort append; never follows a symlink at `path`.
    static func appendToFile(_ path: String, _ text: String) {
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o644)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let bytes = Array(text.utf8)
        _ = write(fd, bytes, bytes.count)
    }
}

/// Absolute path of the program file this process is running, with symlinks
/// resolved. Asks the system directly (`_NSGetExecutablePath`) rather than
/// `Bundle.main`: the helper sits inside Focus.app, whose bundle names a
/// different program (the app), and `install` must copy the helper itself.
public func runningExecutablePath() -> String {
    var size: UInt32 = 0
    _NSGetExecutablePath(nil, &size)
    var buffer = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&buffer, &size) == 0 else { return CommandLine.arguments[0] }
    let raw = String(cString: buffer)
    guard let resolved = realpath(raw, nil) else { return raw }
    defer { free(resolved) }
    return String(cString: resolved)
}
