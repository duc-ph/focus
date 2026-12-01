import Foundation

/// The rules of the typing challenge the app shows before it unblocks,
/// changes settings or uninstalls. The windows live in the app; the rules
/// live here so they can be tested.
public enum Challenge {
    public enum Stage: Equatable {
        case reflect      // type a paragraph about what social media costs
        case purpose      // say what you are about to do
        case acknowledge  // type a one-off confirmation line
    }

    /// The steps before any unblock or uninstall. All three, always: there is
    /// no setting that turns any of them off.
    public static let unblockStages: [Stage] = [.reflect, .purpose, .acknowledge]

    /// The steps before saving a settings change. A change that blocks less
    /// (a site removed or moved off the always list, different hours or days)
    /// is an unblock, so it needs the full challenge. Anything else keeps the
    /// lighter reflection-only step.
    public static func settingsStages(from old: Config, to new: Config) -> [Stage] {
        // Compared by the addresses actually blocked, so tidying an old list
        // ("x.com" + "www.x.com" becoming one line) is not a removal.
        func hosts(_ entries: [String]) -> Set<String> { Set(Sites.hosts(for: entries)) }
        let removedSite = !hosts(old.blocklist).isSubset(of: hosts(new.blocklist + new.alwaysBlocklist))
            || !hosts(old.alwaysBlocklist).isSubset(of: hosts(new.alwaysBlocklist))
        let blocksLess = removedSite || old.schedule != new.schedule
        return blocksLess ? unblockStages : [.reflect]
    }

    /// The steps before "Follow Schedule". Dropping a manual "on" is an
    /// unblock whenever the schedule alone would block fewer sites right now,
    /// so it needs the full challenge; in every other case nothing opens up
    /// and there is nothing to ask. `config` is nil when the settings cannot
    /// be read, which counts as "would block less" (fail closed).
    public static func followScheduleStages(config: Config?, state: State, now: Date) -> [Stage] {
        guard state.effectiveMode(now: now) == .on else { return [] }
        guard let config = config,
              let blockedNow = try? Reconciler.activeHosts(config: config, state: state, now: now).hosts,
              let onSchedule = try? Reconciler.activeHosts(config: config, state: State(), now: now).hosts
        else {
            return unblockStages
        }
        return Set(blockedNow).isSubset(of: Set(onSchedule)) ? [] : unblockStages
    }

    /// The same, reading the settings and the override from disk.
    public static func followScheduleStages(paths: Paths, now: Date = Date()) -> [Stage] {
        followScheduleStages(config: try? Config.load(path: paths.configFile),
                             state: State.load(path: paths.stateFile), now: now)
    }

    /// The acknowledgement step shows one of these plus a one-off code.
    public static let acknowledgements = [
        "I will do exactly what I said and stop when it is done.",
        "This is a deliberate choice, not an impulse or a habit.",
        "I have a real reason and I will not lose myself in the feed.",
        "I am opening this on purpose and I will close it on purpose.",
        "My time is worth more than the next thing the feed shows me.",
    ]
    /// Letters and digits that are hard to mix up (no I, O, 0 or 1).
    static let codeAlphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    public static let minimumPurposeLength = 20

    public static func isPurposeLongEnough(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).count >= minimumPurposeLength
    }

    /// Whether an edit to the typing box is allowed while copying `target`.
    /// Only two edits are: typing the single correct next character at the
    /// end, and deleting from the end. So a paste, a drop, an autocomplete or
    /// a typo is simply not entered. `range` is in UTF-16 units, as AppKit
    /// reports it.
    public static func allowsEdit(typed: String, range: NSRange, replacement: String, target: String) -> Bool {
        let typedLength = (typed as NSString).length
        if replacement.isEmpty {
            return range.location + range.length == typedLength
        }
        guard range.location == typedLength, range.length == 0, replacement.count == 1 else { return false }
        return target.hasPrefix(typed + replacement)
    }
}
