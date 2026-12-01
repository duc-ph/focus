import Foundation

/// Working hours during which the schedule blocklist is blocked.
public struct Schedule: Equatable {
    public var workStart: String  // "HH:MM"
    public var workEnd: String    // "HH:MM"
    public var days: [Int]        // 0 = Monday ... 6 = Sunday

    public init(workStart: String = "09:00", workEnd: String = "18:00", days: [Int] = [0, 1, 2, 3, 4]) {
        self.workStart = workStart
        self.workEnd = workEnd
        self.days = days
    }

    /// "weekdays", "every day", or e.g. "Sat, Sun".
    public func describeDays() -> String {
        let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        let sorted = days.sorted()
        if sorted == Array(0...6) { return "every day" }
        if sorted == [0, 1, 2, 3, 4] { return "weekdays" }
        return sorted.filter { names.indices.contains($0) }.map { names[$0] }.joined(separator: ", ")
    }

    /// Parse "HH:MM" (24-hour) into minutes since midnight.
    public static func minutesOfDay(_ text: String) throws -> Int {
        let invalid = FocusError.config("invalid time '\(text)'; expected HH:MM")
        let parts = text.trimmingCharacters(in: .whitespaces).components(separatedBy: ":")
        guard parts.count == 2 else { throw invalid }
        func number(_ part: String) -> Int? {
            let bytes = Array(part.utf8)
            guard (1...2).contains(bytes.count),
                  bytes.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }) else { return nil }
            return Int(part)
        }
        guard let hour = number(parts[0]), let minute = number(parts[1]),
              hour <= 23, minute <= 59 else { throw invalid }
        return hour * 60 + minute
    }
}

/// Settings for temporary unblocks.
public struct BreakSettings: Equatable {
    /// An inert legacy field kept for file compatibility: breaks come from `menuChoices`.
    public var defaultDuration: String

    /// The lengths offered under "Take a Break…" in the menu.
    public static let menuChoices = ["5m", "15m", "30m", "1h", "2h"]

    public init(defaultDuration: String = "30m") {
        self.defaultDuration = defaultDuration
    }
}

/// Inert legacy fields kept for file compatibility; nothing reads them. The
/// typing challenge is always on (see `Challenge`): `enabled` used to switch
/// its first step off and is now ignored.
public struct Reflection: Equatable {
    public var enabled: Bool
    public var minCharIntervalMs: Int
    public var rapidThreshold: Int
    public var maxChunkBytes: Int

    public init(enabled: Bool = true, minCharIntervalMs: Int = 25, rapidThreshold: Int = 3,
                maxChunkBytes: Int = 4) {
        self.enabled = enabled
        self.minCharIntervalMs = minCharIntervalMs
        self.rapidThreshold = rapidThreshold
        self.maxChunkBytes = maxChunkBytes
    }
}

/// The user's settings, stored as JSON in /Library/focus/etc/config.json.
public struct Config: Equatable {
    /// Site names (see `Sites`) blocked during the schedule window (and by a manual "on").
    public var blocklist: [String]
    /// Blocked around the clock; only a manual "off" break opens these.
    public var alwaysBlocklist: [String]
    public var schedule: Schedule
    public var breakSettings: BreakSettings
    public var reflection: Reflection

    /// The settings a brand-new install starts with (the owner's own). The
    /// feeds are blocked around the clock, so Focus is blocking the moment it
    /// is installed; the sites people also need for real conversations and
    /// videos are blocked during work hours only.
    public static var firstInstall: Config {
        Config(blocklist: defaultScheduledSites, alwaysBlocklist: defaultAlwaysSites)
    }

    // One name per site; `Sites` turns each into the addresses to block.
    public static let defaultAlwaysSites: [String] = [
        "facebook.com", "twitter.com", "x.com", "instagram.com", "tiktok.com", "reddit.com",
        "vnexpress.net", "snapchat.com", "pinterest.com", "discord.com", "threads.com",
    ]
    public static let defaultScheduledSites: [String] = [
        "messenger.com", "youtube.com", "whatsapp.com", "telegram.org",
    ]

    public init(blocklist: [String] = [], alwaysBlocklist: [String] = [],
                schedule: Schedule = Schedule(), breakSettings: BreakSettings = BreakSettings(),
                reflection: Reflection = Reflection()) {
        self.blocklist = blocklist
        self.alwaysBlocklist = alwaysBlocklist
        self.schedule = schedule
        self.breakSettings = breakSettings
        self.reflection = reflection
    }

    // ---- validation --------------------------------------------------------

    /// A conservative hostname: 2+ dot-separated labels of ASCII letters,
    /// digits and hyphens. Rejects whitespace, newlines, schemes, ports, paths
    /// and wildcards, so a blocklist entry can never inject extra lines or
    /// aliases into /etc/hosts when root writes it.
    public static func isValidHostname(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard (1...253).contains(bytes.count) else { return false }
        let labels = bytes.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        let hyphen = UInt8(ascii: "-")
        for label in labels {
            guard (1...63).contains(label.count), label.first != hyphen, label.last != hyphen else {
                return false
            }
            for byte in label {
                let isLetter = (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
                    || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
                let isDigit = byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
                guard isLetter || isDigit || byte == hyphen else { return false }
            }
        }
        return true
    }

    public func validate() throws {
        for (name, entries) in [("blocklist", blocklist), ("always_blocklist", alwaysBlocklist)] {
            for entry in entries where !Config.isValidHostname(entry) {
                throw FocusError.config(
                    "invalid \(name) entry \(entry.debugDescription): expected a bare hostname "
                    + "like 'example.com' (no spaces, slashes, ports or newlines)")
            }
        }
        _ = try Schedule.minutesOfDay(schedule.workStart)
        _ = try Schedule.minutesOfDay(schedule.workEnd)
        guard schedule.days.allSatisfy({ (0...6).contains($0) }) else {
            throw FocusError.config("schedule.days must be integers 0..6 (Mon..Sun)")
        }
        do {
            _ = try parseDuration(breakSettings.defaultDuration)
        } catch let error as FocusError {
            throw FocusError.config("break.default_duration: \(error.message)")
        }
        guard reflection.minCharIntervalMs >= 0 else {
            throw FocusError.config("reflection.min_char_interval_ms must be >= 0")
        }
    }

    // ---- JSON --------------------------------------------------------------

    /// Load and validate the config at `path`. A missing file gives defaults.
    public static func load(path: String) throws -> Config {
        guard FileManager.default.fileExists(atPath: path) else { return .firstInstall }
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw FocusError.config("could not read config at \(path): \(error.localizedDescription)")
        }
        return try Config(jsonData: data, source: path)
    }

    /// Parse and validate JSON text. `source` only names the file in errors.
    public init(jsonData: Data, source: String) throws {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: jsonData, options: [.fragmentsAllowed])
        } catch {
            throw FocusError.config("could not read config at \(source): \(error.localizedDescription)")
        }
        try self.init(jsonObject: object)
    }

    /// Build a config from parsed JSON, filling in defaults for anything
    /// missing and ignoring unknown keys. Throws on any wrong type or value.
    public init(jsonObject: Any) throws {
        guard let root = jsonObject as? [String: Any] else {
            throw FocusError.config("config root must be a JSON object")
        }
        var config = Config()

        config.blocklist = try Config.hostList(root["blocklist"], name: "blocklist")
        config.alwaysBlocklist = try Config.hostList(root["always_blocklist"], name: "always_blocklist")

        let schedule = try Config.section(root["schedule"], name: "schedule")
        if let value = schedule["work_start"] {
            config.schedule.workStart = try Config.string(value, "schedule.work_start")
        }
        if let value = schedule["work_end"] {
            config.schedule.workEnd = try Config.string(value, "schedule.work_end")
        }
        if let value = schedule["days"] {
            let list = value as? [Any] ?? []
            let days = list.compactMap(Config.int)
            guard value is [Any], days.count == list.count else {
                throw FocusError.config("schedule.days must be integers 0..6 (Mon..Sun)")
            }
            config.schedule.days = days
        }

        let breakSection = try Config.section(root["break"], name: "break")
        if let value = breakSection["default_duration"] {
            config.breakSettings.defaultDuration = try Config.string(value, "break.default_duration")
        }

        let reflection = try Config.section(root["reflection"], name: "reflection")
        if let value = reflection["enabled"] {
            guard let flag = Config.bool(value) else {
                throw FocusError.config("reflection.enabled must be true or false")
            }
            config.reflection.enabled = flag
        }
        if let value = reflection["min_char_interval_ms"] {
            config.reflection.minCharIntervalMs = try Config.integer(value, "reflection.min_char_interval_ms")
        }
        if let value = reflection["rapid_threshold"] {
            config.reflection.rapidThreshold = try Config.integer(value, "reflection.rapid_threshold")
        }
        if let value = reflection["max_chunk_bytes"] {
            config.reflection.maxChunkBytes = try Config.integer(value, "reflection.max_chunk_bytes")
        }

        try config.validate()
        self = config
    }

    /// The JSON shape stored on disk (same keys the Python engine used).
    public func jsonObject() -> [String: Any] {
        [
            "blocklist": blocklist,
            "always_blocklist": alwaysBlocklist,
            "schedule": [
                "work_start": schedule.workStart,
                "work_end": schedule.workEnd,
                "days": schedule.days,
            ] as [String: Any],
            "break": ["default_duration": breakSettings.defaultDuration],
            "reflection": [
                "enabled": reflection.enabled,
                "min_char_interval_ms": reflection.minCharIntervalMs,
                "rapid_threshold": reflection.rapidThreshold,
                "max_chunk_bytes": reflection.maxChunkBytes,
            ] as [String: Any],
        ]
    }

    /// Validate, then write the config atomically (mode 0644).
    public func save(path: String) throws {
        try validate()
        try FileSafety.atomicWrite(path, JSONText.encode(jsonObject()), mode: 0o644)
    }

    // ---- JSON value helpers ------------------------------------------------

    private static func section(_ value: Any?, name: String) throws -> [String: Any] {
        guard let value = value, !(value is NSNull) else { return [:] }
        guard let dict = value as? [String: Any] else {
            throw FocusError.config("\(name) must be a JSON object")
        }
        return dict
    }

    /// A list of hostnames with duplicates removed (first occurrence wins).
    private static func hostList(_ value: Any?, name: String) throws -> [String] {
        guard let value = value, !(value is NSNull) else { return [] }
        guard let list = value as? [Any] else {
            throw FocusError.config("\(name) must be a list of hostnames")
        }
        var seen = Set<String>()
        var result: [String] = []
        for item in list {
            guard let host = item as? String else {
                throw FocusError.config("invalid \(name) entry: expected a hostname string")
            }
            if seen.insert(host).inserted { result.append(host) }
        }
        return result
    }

    private static func string(_ value: Any, _ name: String) throws -> String {
        guard let text = value as? String else { throw FocusError.config("\(name) must be a string") }
        return text
    }

    private static func integer(_ value: Any, _ name: String) throws -> Int {
        guard let number = int(value) else { throw FocusError.config("\(name) must be a whole number") }
        return number
    }

    private static func isJSONBoolean(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    /// A JSON whole number (not a boolean, not 1.5).
    private static func int(_ value: Any) -> Int? {
        guard let number = value as? NSNumber, !isJSONBoolean(value) else { return nil }
        return Int(exactly: number.doubleValue)
    }

    private static func bool(_ value: Any) -> Bool? {
        isJSONBoolean(value) ? (value as? Bool) : nil
    }
}

/// Shared JSON writer: pretty-printed, stable key order, newline at the end.
enum JSONText {
    static func encode(_ object: Any, pretty: Bool = true) throws -> Data {
        var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        if pretty { options.insert(.prettyPrinted) }
        var data = try JSONSerialization.data(withJSONObject: object, options: options)
        data.append(UInt8(ascii: "\n"))
        return data
    }
}
