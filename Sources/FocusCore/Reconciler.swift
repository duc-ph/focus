import Foundation

/// Why the sites are (or are not) blocked right now.
public enum Reason: String, Equatable {
    case overrideOn = "override:on"
    case overrideOff = "override:off"
    case schedule = "schedule"
    case scheduleIdle = "schedule-idle"
}

public struct ReconcileResult: Equatable {
    public var desiredBlocked: Bool
    public var wasBlocked: Bool
    public var changed: Bool
    public var reason: Reason
}

/// The single source of truth: config + state + clock -> what the hosts file
/// should contain. launchd runs `tick` once a minute.
public enum Reconciler {
    /// Whether the *schedule* blocklist should be blocked, and why.
    public static func decide(config: Config, state: State, now: Date) throws
        -> (blocked: Bool, reason: Reason) {
        switch state.effectiveMode(now: now) {
        case .off: return (false, .overrideOff)
        case .on: return (true, .overrideOn)
        case nil:
            return try Scheduler.isWorkTime(config.schedule, now: now)
                ? (true, .schedule) : (false, .scheduleIdle)
        }
    }

    /// Every address that should be in the hosts file right now: the listed
    /// sites, each under all its addresses (see `Sites`).
    ///
    /// - Break (override off): nothing. A break opens everything, including
    ///   the always-block list.
    /// - Override on, or inside the work window: always + schedule lists.
    /// - Outside the work window: the always-block list only.
    public static func activeHosts(config: Config, state: State, now: Date) throws
        -> (hosts: [String], reason: Reason) {
        let (sites, reason) = try activeSites(config: config, state: state, now: now)
        return (Sites.hosts(for: sites), reason)
    }

    /// The same as site names, each once, the way Settings lists them.
    public static func activeSites(config: Config, state: State, now: Date) throws
        -> (sites: [String], reason: Reason) {
        let (blocked, reason) = try decide(config: config, state: state, now: now)
        if reason == .overrideOff { return ([], reason) }
        let wanted = blocked ? config.alwaysBlocklist + config.blocklist : config.alwaysBlocklist
        return (Sites.names(wanted), reason)
    }

    /// Make the hosts file match what config + state + clock call for.
    /// Rewrites it only when the blocked/unblocked state flips or the listed
    /// sites drifted from the config.
    public static func reconcile(now: Date, config: Config, state: inout State, paths: Paths,
                                 system: System) throws -> ReconcileResult {
        var stateChanged = state.prune(now: now)
        let (active, reason) = try activeHosts(config: config, state: state, now: now)
        let hosts = HostsFile(path: paths.hostsFile)
        let desired = !active.isEmpty
        let wasBlocked = try hosts.isBlocked()

        let needsChange: Bool
        if desired {
            needsChange = try !wasBlocked || !hosts.matches(active)
        } else {
            needsChange = wasBlocked
        }

        if needsChange {
            if desired {
                try hosts.block(active)
            } else {
                try hosts.unblock()
            }
            system.flushDNS()
            state.lastApplied = desired ? "blocked" : "unblocked"
            stateChanged = true
            system.log("\(desired ? "Blocked" : "Unblocked") sites (\(reason.rawValue))")
        }
        if stateChanged {
            try state.save(path: paths.stateFile)
        }
        return ReconcileResult(desiredBlocked: desired, wasBlocked: wasBlocked,
                               changed: needsChange, reason: reason)
    }

    /// One pass, reading config and state from disk. Throws `.config` for a
    /// malformed config and `.insecurePath` for untrusted directories; in
    /// both cases the hosts file has not been touched.
    public static func tick(now: Date, paths: Paths, system: System) throws -> ReconcileResult {
        try FileSafety.ensureDirs(paths, trust: system.trust)
        let config = try Config.load(path: paths.configFile)
        var state = State.load(path: paths.stateFile)
        return try reconcile(now: now, config: config, state: &state, paths: paths, system: system)
    }
}
