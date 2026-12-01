import XCTest
@testable import FocusCore

final class DurationTests: XCTestCase {
    func testParsesValidDurations() throws {
        let cases: [(String, TimeInterval)] = [
            ("30m", 1800), ("2h", 7200), ("1h30m", 5400), ("45s", 45),
            ("45", 2700),  // bare number = minutes
            ("1d", 86400), ("1h30m15s", 5415), (" 2H ", 7200), ("1 h", 3600),
        ]
        for (text, seconds) in cases {
            XCTAssertEqual(try parseDuration(text), seconds, text)
        }
    }

    func testRejectsInvalidDurations() {
        for text in ["", "  ", "abc", "10x", "-5m", "1h30x", "0", "0m", "1h 30m",
                     "99999999999999999999999m", "9223372036854775807d"] {
            XCTAssertThrowsError(try parseDuration(text), text) { error in
                guard case FocusError.duration = error else { return XCTFail("wrong error for \(text)") }
            }
        }
    }

    func testEveryBreakLengthInTheMenuIsAValidDuration() throws {
        XCTAssertEqual(BreakSettings.menuChoices, ["5m", "15m", "30m", "1h", "2h"])
        for choice in BreakSettings.menuChoices {
            XCTAssertNoThrow(try parseDuration(choice), choice)
        }
        XCTAssertEqual(try parseDuration("1h"), 3600)
    }
}
