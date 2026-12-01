import Foundation

/// The engine works in local wall-clock time, exactly like the Python engine
/// did: the schedule is "09:00 where I am", and timestamps in state.json are
/// written without a time zone, e.g. "2026-11-23T18:38:25".
enum LocalTime {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        return calendar
    }

    /// Day of week (0 = Monday ... 6 = Sunday) and minutes since midnight.
    static func weekdayAndMinutes(_ date: Date) -> (weekday: Int, minutes: Int) {
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        // Calendar counts 1 = Sunday ... 7 = Saturday.
        let weekday = ((parts.weekday ?? 1) + 5) % 7
        return (weekday, (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    /// "YYYY-MM-DDTHH:MM:SS" in local time (seconds precision).
    static func format(_ date: Date) -> String {
        let p = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d",
                      p.year ?? 0, p.month ?? 0, p.day ?? 0, p.hour ?? 0, p.minute ?? 0, p.second ?? 0)
    }

    /// Parse what `format` writes (an optional ".fraction" is accepted and
    /// dropped). Returns nil for anything else.
    static func parse(_ text: String) -> Date? {
        let bytes = Array(text.utf8)
        guard bytes.count >= 19 else { return nil }
        let pattern = Array("dddd-dd-ddTdd:dd:dd".utf8)
        var digits: [Int] = []
        for (index, expected) in pattern.enumerated() {
            let byte = bytes[index]
            if expected == UInt8(ascii: "d") {
                guard byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") else { return nil }
                digits.append(Int(byte - UInt8(ascii: "0")))
            } else if byte != expected {
                return nil
            }
        }
        if bytes.count > 19 {
            let fraction = bytes[20...]
            guard bytes[19] == UInt8(ascii: "."), !fraction.isEmpty,
                  fraction.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }) else { return nil }
        }
        func number(_ range: Range<Int>) -> Int { digits[range].reduce(0) { $0 * 10 + $1 } }
        let wanted = DateComponents(year: number(0..<4), month: number(4..<6), day: number(6..<8),
                                    hour: number(8..<10), minute: number(10..<12), second: number(12..<14))
        guard let date = calendar.date(from: wanted) else { return nil }
        // Calendar silently rolls "month 13" into next year; reject those.
        guard format(date) == String(text.prefix(19)) else { return nil }
        return date
    }
}
