import Foundation

/// What `focus-helper` was asked to do.
public enum HelperCommand: Equatable {
    case tick
    case on(duration: String?)
    case off(duration: String?)
    case auto
    case importConfig(file: String, sha256: String)
    case install
    case uninstall(purge: Bool)
    case status
    case version

    /// Only `status` and `--version` may run without root.
    public var requiresRoot: Bool {
        switch self {
        case .status, .version: return false
        default: return true
        }
    }

    public static let usage = """
        usage: focus-helper <command>
          tick                  run one reconcile pass (launchd runs this every minute)
          on [--for DURATION]   block now, optionally only for e.g. 30m, 2h, 1h30m
          off [--for DURATION]  unblock now, optionally only for a while
          auto                  clear any override and follow the schedule
          import-config FILE --sha256 HEX
                                validate FILE and save it as the config, but only if
                                its SHA-256 is HEX
          install               install or upgrade the root daemon
          uninstall [--purge]   remove the daemon and unblock; --purge also deletes settings
          status                print status as JSON (no root needed)
          --version             print the version
        """

    public static func parse(_ arguments: [String]) throws -> HelperCommand {
        guard let name = arguments.first else { throw FocusError.usage("no command given") }
        let rest = Array(arguments.dropFirst())
        let unexpected = FocusError.usage("unexpected arguments for '\(name)': \(rest.joined(separator: " "))")

        switch name {
        case "on", "off":
            var duration: String?
            if !rest.isEmpty {
                guard rest.count == 2, rest[0] == "--for" else {
                    throw FocusError.usage("'\(name)' takes only an optional '--for DURATION'")
                }
                duration = rest[1]
            }
            return name == "on" ? .on(duration: duration) : .off(duration: duration)
        case "import-config":
            let hexDigits = Set("0123456789abcdef")
            guard rest.count == 3, rest[1] == "--sha256", rest[2].count == 64,
                  rest[2].allSatisfy(hexDigits.contains) else {
                throw FocusError.usage("'import-config' takes FILE --sha256 <64 lowercase hex digits>")
            }
            return .importConfig(file: rest[0], sha256: rest[2])
        case "uninstall":
            if rest.isEmpty { return .uninstall(purge: false) }
            guard rest == ["--purge"] else { throw unexpected }
            return .uninstall(purge: true)
        case "tick", "auto", "install", "status", "--version":
            guard rest.isEmpty else { throw unexpected }
            switch name {
            case "tick": return .tick
            case "auto": return .auto
            case "install": return .install
            case "status": return .status
            default: return .version
            }
        default:
            throw FocusError.usage("unknown command '\(name)'")
        }
    }
}

/// The whole behaviour of the `focus-helper` executable, kept in the library
/// so it can be tested. `main.swift` only passes in the real arguments.
public enum HelperCLI {
    /// What every error line starts with. The app looks for it in what
    /// osascript reports back (`AdminPrompt.outcome`).
    public static let errorPrefix = "focus: error: "
    /// `--version` prints this followed by the version (`Setup.parseVersion` reads it).
    public static let versionPrefix = "focus "

    /// Run one command. Returns the process exit status: 0 success, 1 error,
    /// 2 bad command line. Errors go to `err` as "focus: error: <message>".
    ///
    /// Every command that changes anything requires `isRoot`. The helper never
    /// escalates by itself; the app runs it through the macOS admin prompt.
    public static func run(arguments: [String], isRoot: Bool, paths: Paths, system: System,
                           now: Date = Date(), out: (String) -> Void, err: (String) -> Void) -> Int32 {
        let command: HelperCommand
        do {
            command = try HelperCommand.parse(arguments)
        } catch {
            err(errorPrefix + message(error))
            err(HelperCommand.usage)
            return 2
        }
        if command.requiresRoot && !isRoot {
            err(errorPrefix + "'\(arguments[0])' must be run as root")
            return 1
        }
        do {
            try execute(command, paths: paths, system: system, now: now, out: out)
            return 0
        } catch {
            err(errorPrefix + message(error))
            return 1
        }
    }

    private static func message(_ error: Error) -> String {
        (error as? FocusError)?.message ?? error.localizedDescription
    }

    private static func execute(_ command: HelperCommand, paths: Paths, system: System, now: Date,
                                out: (String) -> Void) throws {
        // The two read-only commands.
        switch command {
        case .version: return out(versionPrefix + focusVersion)
        case .status: return out(try Status.current(paths: paths, now: now).json())
        default: break
        }

        // Everything else changes something, so only one may run at a time:
        // the once-a-minute tick and a menu command both load, change and
        // save state.json, and the later save would undo the earlier one.
        let lock: FileLock?
        if case .uninstall = command {
            // Uninstall must work on a damaged or half-removed install too.
            lock = try? FileLock(path: paths.lockFile, trust: system.trust)
        } else {
            try FileSafety.ensureDirs(paths, trust: system.trust)
            lock = try FileLock(path: paths.lockFile, trust: system.trust)
        }
        defer { lock?.unlock() }

        switch command {
        case .version, .status:
            break  // handled above

        case .tick:
            do {
                _ = try Reconciler.tick(now: now, paths: paths, system: system)
            } catch FocusError.config(let message) {
                // A malformed config must not fail the root daemon: skip this
                // pass and leave the hosts file as it is until the config is fixed.
                system.log("skipping tick — invalid config: \(message)")
            }

        case .on(let duration):
            try setOverride(.on, duration: duration, paths: paths, system: system, now: now)

        case .off(let duration):
            try setOverride(.off, duration: duration, paths: paths, system: system, now: now)

        case .auto:
            var state = State.load(path: paths.stateFile)
            state.clearOverride(now: now)
            try state.save(path: paths.stateFile)
            _ = try Reconciler.tick(now: now, paths: paths, system: system)

        case .importConfig(let file, let sha256):
            let data = try readRegularFile(file)
            // The app approved these exact bytes; a file swapped in since then is refused.
            guard ConfigDraft.sha256(data) == sha256 else {
                throw FocusError.io("the settings file changed after it was approved; nothing was saved")
            }
            let config = try Config(jsonData: data, source: file)
            try config.save(path: paths.configFile)
            out("Saved config -> \(paths.configFile)")
            _ = try Reconciler.tick(now: now, paths: paths, system: system)

        case .install:
            try Service.install(paths: paths, system: system)
            out("Installed daemon -> \(paths.plistFile)")

        case .uninstall(let purge):
            let removed = try Service.uninstall(paths: paths, system: system, purge: purge, now: now)
            out("Daemon removed and sites unblocked.")
            if purge {
                for path in removed { out("  removed \(path)") }
            }
        }
    }

    /// Save an override, then apply it straight away.
    private static func setOverride(_ mode: OverrideMode, duration: String?, paths: Paths,
                                    system: System, now: Date) throws {
        let expiresAt = try duration.map { now + (try parseDuration($0)) }
        var state = State.load(path: paths.stateFile)
        state.setOverride(mode, expiresAt: expiresAt, now: now)
        try state.save(path: paths.stateFile)
        _ = try Reconciler.tick(now: now, paths: paths, system: system)
    }

    /// Read a file the caller handed to root. Refuses symlinks (root must not
    /// be pointed at a file the caller could not read themselves), anything
    /// that is not a plain file, and anything implausibly large: it never
    /// reads more than one byte past the limit, however big the file is.
    private static func readRegularFile(_ path: String) throws -> Data {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ELOOP { throw FocusError.io("refusing to import a symlinked path: \(path)") }
            throw FocusError.io("cannot open \(path): \(String(cString: strerror(errno)))")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, FileSafety.isRegularFile(info) else {
            throw FocusError.io("not a regular file: \(path)")
        }
        let limit = 1_000_000
        let data = handle.readData(ofLength: limit + 1)
        guard data.count <= limit else { throw FocusError.io("file too large: \(path)") }
        return data
    }
}
