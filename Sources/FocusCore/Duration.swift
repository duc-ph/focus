import Foundation

private let unitSeconds: [UInt8: Int] = [
    UInt8(ascii: "s"): 1, UInt8(ascii: "m"): 60, UInt8(ascii: "h"): 3600, UInt8(ascii: "d"): 86400,
]

/// Parse "30m", "2h", "1h30m", "45s", "1d" into seconds. A bare number means
/// minutes ("45" = 45 minutes). Zero, negative and garbage input are rejected.
public func parseDuration(_ text: String) throws -> TimeInterval {
    let raw = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8)
    guard !raw.isEmpty else { throw FocusError.duration("empty duration") }
    let invalid = FocusError.duration(
        "invalid duration: '\(text)' (try '30m', '2h', '1h30m', or '45s')")

    var total = 0
    var index = 0
    while index < raw.count {
        // One token: digits, optional spaces, optional unit letter.
        var value = 0
        var digitCount = 0
        while index < raw.count, raw[index] >= UInt8(ascii: "0"), raw[index] <= UInt8(ascii: "9") {
            let digit = Int(raw[index] - UInt8(ascii: "0"))
            let (timesTen, overflow1) = value.multipliedReportingOverflow(by: 10)
            let (next, overflow2) = timesTen.addingReportingOverflow(digit)
            if overflow1 || overflow2 { throw invalid }
            value = next
            digitCount += 1
            index += 1
        }
        guard digitCount > 0 else { throw invalid }
        while index < raw.count, raw[index] == 32 || (9...13).contains(raw[index]) { index += 1 }
        var unit = 60
        if index < raw.count, let seconds = unitSeconds[raw[index]] {
            unit = seconds
            index += 1
        }
        let (tokenSeconds, overflow1) = value.multipliedReportingOverflow(by: unit)
        let (sum, overflow2) = total.addingReportingOverflow(tokenSeconds)
        if overflow1 || overflow2 { throw invalid }
        total = sum
    }
    guard total > 0 else { throw invalid }
    return TimeInterval(total)
}
