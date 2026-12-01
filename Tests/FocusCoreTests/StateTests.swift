import XCTest
@testable import FocusCore

final class StateTests: XCTestCase {
    private let now = localDate(2026, 6, 11, 12, 0)

    private func load(_ json: String) -> State {
        let path = makeTempDir() + "/state.json"
        writeText(path, json)
        return State.load(path: path)
    }

    func testSetAndLoadRoundTrip() throws {
        let path = makeTempDir() + "/state.json"
        var state = State()
        state.setOverride(.off, expiresAt: now + 30 * 60, now: now)
        state.lastApplied = "unblocked"
        try state.save(path: path)

        let loaded = State.load(path: path)
        XCTAssertEqual(loaded.mode, .off)
        XCTAssertEqual(loaded.expiresAt, now + 30 * 60)
        XCTAssertEqual(loaded, state)
        XCTAssertEqual(mode(path), 0o644)  // world-readable so the app can read it
    }

    func testEffectiveModeExpiry() {
        var state = State()
        state.setOverride(.off, expiresAt: now + 10 * 60, now: now)
        XCTAssertEqual(state.effectiveMode(now: now), .off)
        XCTAssertEqual(state.effectiveMode(now: now + 5 * 60), .off)
        // At/after expiry it no longer applies.
        XCTAssertNil(state.effectiveMode(now: now + 10 * 60))
        XCTAssertNil(state.effectiveMode(now: now + 11 * 60))
    }

    func testPermanentOverrideNeverExpires() {
        var state = State()
        state.setOverride(.on, expiresAt: nil, now: now)
        XCTAssertEqual(state.effectiveMode(now: now + 365 * 86400), .on)
        XCTAssertNil(state.remaining(now: now))
    }

    func testPruneClearsExpiredOverride() {
        var state = State()
        state.setOverride(.off, expiresAt: now + 10 * 60, now: now)
        XCTAssertFalse(state.prune(now: now))  // not yet expired
        XCTAssertTrue(state.prune(now: now + 11 * 60))
        XCTAssertNil(state.mode)
        XCTAssertNil(state.expiresAt)
        XCTAssertEqual(state.updatedAt, now + 11 * 60)
    }

    func testRemaining() {
        var state = State()
        XCTAssertNil(state.remaining(now: now))
        state.setOverride(.off, expiresAt: now + 30 * 60, now: now)
        XCTAssertEqual(state.remaining(now: now), 30 * 60)
        XCTAssertNil(state.remaining(now: now + 31 * 60))
    }

    func testClearOverride() {
        var state = State()
        state.setOverride(.on, expiresAt: now + 60, now: now)
        state.clearOverride(now: now + 5)
        XCTAssertNil(state.mode)
        XCTAssertNil(state.expiresAt)
        XCTAssertEqual(state.updatedAt, now + 5)
    }

    func testMissingFileGivesDefaults() {
        let state = State.load(path: makeTempDir() + "/nope.json")
        XCTAssertEqual(state, State())
        XCTAssertNil(state.effectiveMode(now: now))
    }

    // ---- compatibility with files written by the Python engine -------------

    func testLoadsStateWrittenByThePythonEngine() {
        let state = load("""
        {
          "override": {
            "mode": "off",
            "expires_at": "2026-06-11T12:30:00"
          },
          "last_applied": "unblocked",
          "updated_at": "2026-06-11T12:00:00"
        }

        """)
        XCTAssertEqual(state.mode, .off)
        XCTAssertEqual(state.expiresAt, localDate(2026, 6, 11, 12, 30))
        XCTAssertEqual(state.lastApplied, "unblocked")
        XCTAssertEqual(state.updatedAt, now)
    }

    func testLoadsIdleStateWithNulls() {
        let state = load(#"{"override": {"mode": null, "expires_at": null}, "last_applied": "blocked", "updated_at": "2026-11-23T18:38:25"}"#)
        XCTAssertNil(state.mode)
        XCTAssertNil(state.expiresAt)
        XCTAssertEqual(state.lastApplied, "blocked")
        XCTAssertEqual(state.updatedAt, localDate(2026, 11, 23, 18, 38, 25))
    }

    func testLoadsTimestampWithFractionalSeconds() {
        let state = load(#"{"override": {"mode": "on", "expires_at": "2026-06-11T12:30:00.123456"}}"#)
        XCTAssertEqual(state.expiresAt, localDate(2026, 6, 11, 12, 30))
    }

    func testSavesTheFormatThePythonEngineWrote() throws {
        let path = makeTempDir() + "/state.json"
        var state = State()
        state.setOverride(.off, expiresAt: localDate(2026, 6, 11, 12, 30, 5), now: now)
        try state.save(path: path)
        let root = try JSONSerialization.jsonObject(with: Data(readText(path).utf8)) as! NSDictionary
        let expected: NSDictionary = [
            "override": ["mode": "off", "expires_at": "2026-06-11T12:30:05"],
            "last_applied": NSNull(),
            "updated_at": "2026-06-11T12:00:00",
        ]
        XCTAssertEqual(root, expected)

        try State().save(path: path)
        let empty = try JSONSerialization.jsonObject(with: Data(readText(path).utf8)) as! NSDictionary
        let expectedEmpty: NSDictionary = [
            "override": ["mode": NSNull(), "expires_at": NSNull()],
            "last_applied": NSNull(),
            "updated_at": NSNull(),
        ]
        XCTAssertEqual(empty, expectedEmpty)
    }

    // ---- corrupt state must never crash a root tick -------------------------

    func testCorruptTimestampFallsBackToNoOverride() {
        XCTAssertEqual(load(#"{"override": {"mode": "off", "expires_at": "not-a-date"}}"#), State())
        XCTAssertEqual(load(#"{"override": {"mode": "off", "expires_at": "2026-13-45T99:99:99"}}"#), State())
        XCTAssertEqual(load(#"{"override": {"mode": "off", "expires_at": 12345}}"#), State())
        XCTAssertEqual(load(#"{"override": {"mode": "off"}, "updated_at": "yesterday"}"#), State())
    }

    func testUnknownModeIsIgnored() {
        XCTAssertNil(load(#"{"override": {"mode": "banana"}}"#).mode)
        XCTAssertNil(load(#"{"override": {"mode": 1}}"#).mode)
    }

    func testMalformedFilesGiveDefaults() {
        for text in ["", "{not json", "[1,2]", "\"text\"", #"{"override": "off"}"#, #"{"override": [1]}"#] {
            XCTAssertEqual(load(text), State(), text)
        }
    }
}
