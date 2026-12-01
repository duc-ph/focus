import Foundation

/// A manual override of the schedule.
public enum OverrideMode: String, Equatable {
    case on   // force blocked
    case off  // force unblocked (a break)
}

/// Runtime state stored in /Library/focus/var/state.json: the manual override
/// and its optional expiry. A temporary "off" is an override with `expiresAt`;
/// once it passes, the schedule takes over again.
public struct State: Equatable {
    public var mode: OverrideMode?   // nil = follow the schedule
    public var expiresAt: Date?      // nil = until changed
    public var lastApplied: String?  // "blocked" / "unblocked"
    public var updatedAt: Date?

    public init(mode: OverrideMode? = nil, expiresAt: Date? = nil, lastApplied: String? = nil,
                updatedAt: Date? = nil) {
        self.mode = mode
        self.expiresAt = expiresAt
        self.lastApplied = lastApplied
        self.updatedAt = updatedAt
    }

    // ---- JSON --------------------------------------------------------------

    /// Load state. A missing, corrupt or hand-edited file must never crash a
    /// root tick, so anything unreadable gives "no override".
    public static func load(path: String) -> State {
        (try? parse(path: path)) ?? State()
    }

    private struct Corrupt: Error {}

    private static func parse(path: String) throws -> State {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Corrupt()
        }
        var override: [String: Any] = [:]
        if let value = root["override"], !(value is NSNull) {
            guard let dict = value as? [String: Any] else { throw Corrupt() }
            override = dict
        }
        return State(mode: (override["mode"] as? String).flatMap(OverrideMode.init(rawValue:)),
                     expiresAt: try timestamp(override["expires_at"]),
                     lastApplied: root["last_applied"] as? String,
                     updatedAt: try timestamp(root["updated_at"]))
    }

    /// An optional timestamp: nil when absent, throws when present but invalid.
    private static func timestamp(_ value: Any?) throws -> Date? {
        guard let value = value, !(value is NSNull) else { return nil }
        guard let text = value as? String, let date = LocalTime.parse(text) else { throw Corrupt() }
        return date
    }

    /// Write state atomically, world-readable so the app can read it.
    public func save(path: String) throws {
        let object: [String: Any] = [
            "override": [
                "mode": mode?.rawValue ?? NSNull(),
                "expires_at": expiresAt.map(LocalTime.format) ?? NSNull(),
            ] as [String: Any],
            "last_applied": lastApplied ?? NSNull(),
            "updated_at": updatedAt.map(LocalTime.format) ?? NSNull(),
        ]
        try FileSafety.atomicWrite(path, JSONText.encode(object), mode: 0o644)
    }

    // ---- override logic ----------------------------------------------------

    public mutating func setOverride(_ mode: OverrideMode, expiresAt: Date?, now: Date) {
        self.mode = mode
        self.expiresAt = expiresAt
        self.updatedAt = now
    }

    public mutating func clearOverride(now: Date) {
        mode = nil
        expiresAt = nil
        updatedAt = now
    }

    public func isExpired(now: Date) -> Bool {
        guard mode != nil, let expiresAt = expiresAt else { return false }
        return now >= expiresAt
    }

    /// Clear an expired override. Returns true if the state changed.
    public mutating func prune(now: Date) -> Bool {
        guard isExpired(now: now) else { return false }
        clearOverride(now: now)
        return true
    }

    /// The active override, or nil if there is none or it has expired.
    public func effectiveMode(now: Date) -> OverrideMode? {
        isExpired(now: now) ? nil : mode
    }

    /// Seconds until the override expires; nil if permanent or absent.
    public func remaining(now: Date) -> TimeInterval? {
        guard effectiveMode(now: now) != nil, let expiresAt = expiresAt else { return nil }
        return expiresAt.timeIntervalSince(now)
    }
}
