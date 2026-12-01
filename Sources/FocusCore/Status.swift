import Foundation

/// A read-only snapshot for the app, computed from config + state + hosts
/// file. Needs no privileges and writes nothing.
public struct Status: Equatable {
    public enum Blocking: String, Equatable {
        case blocked, open
        case unknown  // the hosts file could not be read
    }

    public var blocking: Blocking
    public var overrideMode: OverrideMode?
    public var remainingSeconds: Int?  // until a temporary override expires
    public var reason: Reason
    public var workStart: String
    public var workEnd: String
    public var days: String            // e.g. "weekdays"
    public var alwaysSites: Int
    public var scheduledSites: Int
    public var activeSites: Int        // how many sites should be blocked right now
    public var version: String

    /// Throws `.config` if the config file is malformed.
    public static func current(paths: Paths, now: Date = Date()) throws -> Status {
        let config = try Config.load(path: paths.configFile)
        let state = State.load(path: paths.stateFile)
        let isBlocked = try? HostsFile(path: paths.hostsFile).isBlocked()
        // Sites are counted the way Settings lists them, not by the addresses behind each.
        let (active, reason) = try Reconciler.activeSites(config: config, state: state, now: now)
        return Status(
            blocking: isBlocked.map { $0 ? .blocked : .open } ?? .unknown,
            overrideMode: state.effectiveMode(now: now),
            remainingSeconds: state.remaining(now: now).map { Int($0) },
            reason: reason,
            workStart: config.schedule.workStart,
            workEnd: config.schedule.workEnd,
            days: config.schedule.describeDays(),
            alwaysSites: Sites.names(config.alwaysBlocklist).count,
            scheduledSites: Sites.names(config.blocklist).count,
            activeSites: active.count,
            version: focusVersion)
    }

    /// The first line of the menu, e.g. "On a break — 12m left".
    public var headline: String {
        let sites = activeSites == 1 ? "1 site" : "\(activeSites) sites"
        switch (blocking, overrideMode) {
        case (.unknown, _):
            return "State unknown"
        case (.blocked, .on?):
            if let seconds = remainingSeconds {
                return "Blocking \(sites) — for \(Status.timeLeft(seconds)) more"
            }
            return "Blocking \(sites) — turned on by you"
        case (.blocked, _):
            return "Blocking \(sites) — \(reason == .scheduleIdle ? "outside work hours" : "work hours")"
        case (.open, .off?):
            if let seconds = remainingSeconds {
                return "On a break — \(Status.timeLeft(seconds)) left"
            }
            return "Blocking is turned off"
        case (.open, _):
            return "Nothing is blocked right now"
        }
    }

    /// Something the menu can offer. Which ones it shows depends on what is
    /// going on, so the menu never lists a choice that would do nothing.
    public enum Action: Equatable {
        case blockEverything  // block the scheduled sites too, outside work hours
        case takeBreak        // open everything for a set time
        case turnOff          // open everything until turned back on
        case endBreak         // stop a break early
        case turnBackOn       // undo "turn off"
        case backToSchedule   // undo "block everything"

        public var title: String {
            switch self {
            case .blockEverything: return "Block Scheduled Sites Now"
            case .takeBreak: return "Take a Break"
            case .turnOff: return "Turn Off Blocking…"
            case .endBreak: return "End Break Now"
            case .turnBackOn: return "Turn Blocking Back On"
            case .backToSchedule: return "Go Back to the Schedule"
            }
        }
    }

    /// The actions to offer right now, in menu order.
    public var actions: [Action] {
        switch overrideMode {
        case .off?:
            return [remainingSeconds != nil ? .endBreak : .turnBackOn]
        case .on?:
            return [.takeBreak, .turnOff, .backToSchedule]
        case nil:
            let more: [Action] = reason == .scheduleIdle && scheduledSites > 0 ? [.blockEverything] : []
            return more + (activeSites > 0 ? [.takeBreak, .turnOff] : [])
        }
    }

    /// Shown next to the menu-bar icon: the time left on a break, else nothing.
    public var menuBarText: String? {
        guard overrideMode == .off, let seconds = remainingSeconds else { return nil }
        return Status.timeLeft(seconds)
    }

    /// The second line of the menu: the schedule and how many sites are listed.
    public var detail: String {
        "\(workStart)–\(workEnd), \(days) · \(alwaysSites) always + \(scheduledSites) scheduled"
    }

    /// "1h 30m", "2h" or "12m". Minutes round up, so it never says "0m".
    private static func timeLeft(_ seconds: Int) -> String {
        if seconds >= 3600 {
            let hours = seconds / 3600, minutes = (seconds % 3600) / 60
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(max(1, (seconds + 59) / 60))m"
    }

    /// One line of JSON, the same shape the Python `focus status` printed.
    public func json() -> String {
        let object: [String: Any] = [
            "status": blocking.rawValue,
            "override": [
                "mode": overrideMode?.rawValue ?? NSNull(),
                "remaining_seconds": remainingSeconds ?? NSNull(),
            ] as [String: Any],
            "reason": reason.rawValue,
            "schedule": ["work_start": workStart, "work_end": workEnd, "days": days],
            "always_sites": alwaysSites,
            "scheduled_sites": scheduledSites,
            "active_sites": activeSites,
            "version": version,
        ]
        let data = (try? JSONText.encode(object, pretty: false)) ?? Data()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
}
