import XCTest
@testable import FocusCore

final class ConfigTests: XCTestCase {
    private func load(_ json: String) throws -> Config {
        let path = makeTempDir() + "/config.json"
        writeText(path, json)
        return try Config.load(path: path)
    }

    private func assertConfigError(_ body: @autoclosure () throws -> Any, _ label: String = "",
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try body(), label, file: file, line: line) { error in
            guard case FocusError.config = error else {
                return XCTFail("expected a config error, got \(error)", file: file, line: line)
            }
        }
    }

    // ---- defaults and round trip ------------------------------------------

    func testDefaultRoundTrip() throws {
        let path = makeTempDir() + "/config.json"
        try Config.firstInstall.save(path: path)
        let loaded = try Config.load(path: path)
        XCTAssertEqual(loaded, Config.firstInstall)
        XCTAssertEqual(loaded.schedule.workStart, "09:00")
        XCTAssertEqual(loaded.schedule.workEnd, "18:00")
        XCTAssertTrue(loaded.alwaysBlocklist.contains("x.com"))
        XCTAssertEqual(mode(path), 0o644)
    }

    func testAFirstInstallBlocksTheDefaultSitesAroundTheClock() {
        let config = Config.firstInstall
        XCTAssertEqual(config.alwaysBlocklist, [
            "facebook.com", "twitter.com", "x.com", "instagram.com", "tiktok.com", "reddit.com",
            "vnexpress.net", "snapchat.com", "pinterest.com", "discord.com", "threads.com",
        ])
        XCTAssertEqual(config.blocklist, ["messenger.com", "youtube.com", "whatsapp.com", "telegram.org"])
        XCTAssertEqual(config.schedule.days, [0, 1, 2, 3, 4])
        XCTAssertEqual(config.breakSettings.defaultDuration, "30m")
        XCTAssertEqual(config.reflection, Reflection(enabled: true, minCharIntervalMs: 25,
                                                     rapidThreshold: 3, maxChunkBytes: 4))
    }

    func testLoadMissingFileReturnsDefault() throws {
        XCTAssertEqual(try Config.load(path: makeTempDir() + "/absent.json"), Config.firstInstall)
    }

    func testPartialConfigMergesDefaults() throws {
        let config = try load(#"{"schedule": {"work_end": "17:00"}}"#)
        XCTAssertEqual(config.schedule.workStart, "09:00")
        XCTAssertEqual(config.schedule.workEnd, "17:00")
        // Lists missing from an existing file stay empty; only a brand-new
        // install gets the default sites.
        XCTAssertEqual(config.blocklist, [])
        XCTAssertEqual(config.alwaysBlocklist, [])
    }

    func testUnknownKeysAreIgnored() throws {
        let config = try load(#"{"schedule": {"work_end": "17:00", "bogus": 1}, "surprise": true}"#)
        XCTAssertEqual(config.schedule.workEnd, "17:00")
    }

    func testNullSectionsAndEmptyListsLoadAsAnEmptyConfig() throws {
        let config = try load(#"{"blocklist": [], "always_blocklist": null, "schedule": null, "break": null, "reflection": null}"#)
        XCTAssertEqual(config, Config())
    }

    func testLoadsConfigWrittenByThePythonEngine() throws {
        let config = try load("""
        {
          "blocklist": [
            "messenger.com",
            "www.youtube.com"
          ],
          "always_blocklist": [
            "facebook.com",
            "www.threads.com"
          ],
          "schedule": {
            "work_start": "08:30",
            "work_end": "18:00",
            "days": [
              0,
              1,
              6
            ]
          },
          "break": {
            "default_duration": "45m"
          },
          "reflection": {
            "enabled": false,
            "min_char_interval_ms": 30,
            "rapid_threshold": 5,
            "max_chunk_bytes": 8
          }
        }

        """)
        XCTAssertEqual(config.blocklist, ["messenger.com", "www.youtube.com"])
        XCTAssertEqual(config.alwaysBlocklist, ["facebook.com", "www.threads.com"])
        XCTAssertEqual(config.schedule, Schedule(workStart: "08:30", workEnd: "18:00", days: [0, 1, 6]))
        XCTAssertEqual(config.breakSettings.defaultDuration, "45m")
        XCTAssertEqual(config.reflection, Reflection(enabled: false, minCharIntervalMs: 30,
                                                     rapidThreshold: 5, maxChunkBytes: 8))
    }

    func testSavedFileUsesTheExistingJSONKeys() throws {
        let path = makeTempDir() + "/config.json"
        var config = Config(blocklist: ["a.com"], alwaysBlocklist: ["b.com"])
        config.schedule = Schedule(workStart: "10:00", workEnd: "16:00", days: [5, 6])
        try config.save(path: path)

        let text = readText(path)
        XCTAssertTrue(text.hasSuffix("}\n"))
        let root = try JSONSerialization.jsonObject(with: Data(text.utf8)) as! NSDictionary
        let expected: NSDictionary = [
            "blocklist": ["a.com"],
            "always_blocklist": ["b.com"],
            "schedule": ["work_start": "10:00", "work_end": "16:00", "days": [5, 6]],
            "break": ["default_duration": "30m"],
            "reflection": ["enabled": true, "min_char_interval_ms": 25,
                           "rapid_threshold": 3, "max_chunk_bytes": 4],
        ]
        XCTAssertEqual(root, expected)
        // Booleans stay booleans (not 1/0) so the Python-era format is preserved.
        XCTAssertTrue(text.contains("\"enabled\" : true"))
    }

    func testBlocklistsAreDeduplicatedKeepingOrder() throws {
        let config = try load(#"{"blocklist": ["b.com", "a.com", "b.com"], "always_blocklist": ["z.com", "z.com"]}"#)
        XCTAssertEqual(config.blocklist, ["b.com", "a.com"])
        XCTAssertEqual(config.alwaysBlocklist, ["z.com"])
    }

    // ---- hostname validation: the /etc/hosts injection defence -------------

    func testBlocklistRejectsNonHostnames() {
        let bad = [
            "x.com\n1.2.3.4\tapple.com",   // newline injection
            "evil.com 0.0.0.0 bank.com",   // whitespace aliasing
            "x.com\t9.9.9.9",              // tab
            "http://x.com",                // scheme
            "x.com/path",                  // path
            "x.com:8080",                  // port
            "",                            // empty
            "x.com\n",                     // trailing newline
            "x.com\r\n",
            " x.com",
            "x.com ",
            "localhost",                   // single label
            "*.x.com",                     // wildcard
            "x.com.",                      // trailing dot
            "a..com",                      // empty label
            "-a.com", "a-.com", "a.-com", "a.com-",
            "exämple.com",                 // non-ASCII
            "x.com\u{2028}evil.com",       // unicode line separator
            "x.com#comment",
            String(repeating: "a", count: 64) + ".com",          // label too long
            String(repeating: "a.", count: 127) + "com",         // 257 chars total
        ]
        for entry in bad {
            assertConfigError(try Config(blocklist: [entry]).validate(), "blocklist \(entry.debugDescription)")
            assertConfigError(try Config(alwaysBlocklist: [entry]).validate(), "always \(entry.debugDescription)")
        }
    }

    func testBlocklistAcceptsPlainHostnames() throws {
        try Config(blocklist: ["x.com", "www.facebook.com", "web.whatsapp.com", "a-b.c0.io",
                               "1.2.3.4", String(repeating: "a", count: 63) + ".com"]).validate()
    }

    func testBlocklistMustBeAListOfStrings() {
        assertConfigError(try load(#"{"blocklist": "x.com"}"#))
        assertConfigError(try load(#"{"always_blocklist": {"a": 1}}"#))
        assertConfigError(try load(#"{"blocklist": ["x.com", 123]}"#))
        assertConfigError(try load(#"{"always_blocklist": [null]}"#))
    }

    // ---- schedule / break / reflection validation ---------------------------

    func testInvalidTimesRejected() {
        for bad in ["25:00", "12:60", "9", "ab:cd", "", "09:00:00", "-1:00", "0900", "123:00"] {
            assertConfigError(try Config(schedule: Schedule(workStart: bad)).validate(), bad)
            assertConfigError(try Config(schedule: Schedule(workEnd: bad)).validate(), bad)
        }
        assertConfigError(try load(#"{"schedule": {"work_start": 900}}"#))
        assertConfigError(try load(#"{"schedule": {"work_end": null}}"#))
    }

    func testTimesAcceptedTheWayPythonStrptimeDid() throws {
        try Config(schedule: Schedule(workStart: "9:00", workEnd: " 23:59 ")).validate()
        try Config(schedule: Schedule(workStart: "00:00", workEnd: "0:5")).validate()
    }

    func testInvalidDaysRejected() {
        assertConfigError(try Config(schedule: Schedule(days: [0, 9])).validate())
        assertConfigError(try Config(schedule: Schedule(days: [-1])).validate())
        assertConfigError(try load(#"{"schedule": {"days": ["monday"]}}"#))
        assertConfigError(try load(#"{"schedule": {"days": [1.5]}}"#))
        assertConfigError(try load(#"{"schedule": {"days": "01234"}}"#))
    }

    func testDescribeDays() {
        XCTAssertEqual(Schedule(days: [0, 1, 2, 3, 4]).describeDays(), "weekdays")
        XCTAssertEqual(Schedule(days: [4, 3, 2, 1, 0]).describeDays(), "weekdays")
        XCTAssertEqual(Schedule(days: Array(0...6)).describeDays(), "every day")
        XCTAssertEqual(Schedule(days: [6, 5]).describeDays(), "Sat, Sun")
        XCTAssertEqual(Schedule(days: []).describeDays(), "")
    }

    func testInvalidBreakDurationRejected() {
        assertConfigError(try load(#"{"break": {"default_duration": "soon"}}"#))
        assertConfigError(try load(#"{"break": {"default_duration": 30}}"#))
    }

    func testInvalidReflectionSettingsRejected() {
        assertConfigError(try load(#"{"reflection": {"min_char_interval_ms": -1}}"#))
        assertConfigError(try load(#"{"reflection": {"min_char_interval_ms": "25"}}"#))
        assertConfigError(try load(#"{"reflection": {"enabled": "yes"}}"#))
        assertConfigError(try load(#"{"reflection": {"rapid_threshold": true}}"#))
    }

    func testSectionsMustBeObjects() {
        assertConfigError(try load(#"{"schedule": [1, 2]}"#))
        assertConfigError(try load(#"{"reflection": "on"}"#))
    }

    // ---- malformed files ----------------------------------------------------

    func testRootMustBeAJSONObject() {
        assertConfigError(try load("[1, 2, 3]"))
        assertConfigError(try load("\"hello\""))
    }

    func testInvalidJSONRejected() {
        assertConfigError(try load("{not json"))
        assertConfigError(try load(""))
    }

    func testSaveRefusesAnInvalidConfigAndWritesNothing() {
        let path = makeTempDir() + "/config.json"
        assertConfigError(try Config(blocklist: ["x.com\n1.2.3.4 apple.com"]).save(path: path))
        XCTAssertFalse(exists(path))
    }
}
