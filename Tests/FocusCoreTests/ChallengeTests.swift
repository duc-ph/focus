import XCTest
@testable import FocusCore

final class ChallengeTests: XCTestCase {
    // ---- which steps are required ------------------------------------------------

    func testUnblockingAlwaysNeedsAllThreeSteps() {
        XCTAssertEqual(Challenge.unblockStages, [.reflect, .purpose, .acknowledge])
    }

    func testTheOldSwitchThatTurnedTheReflectionOffIsIgnored() {
        var old = base
        old.reflection.enabled = false  // as saved by an earlier version
        var more = old
        more.blocklist.append("d.com")
        XCTAssertEqual(Challenge.settingsStages(from: old, to: more), [.reflect])
        var less = old
        less.blocklist = []
        XCTAssertEqual(Challenge.settingsStages(from: old, to: less), [.reflect, .purpose, .acknowledge])
        XCTAssertEqual(Challenge.followScheduleStages(config: old, state: State(mode: .on, expiresAt: nil),
                                                      now: localDate(2026, 6, 11, 20, 0)),
                       [.reflect, .purpose, .acknowledge])
    }

    func testPurposeMustBeTwentyCharactersAfterTrimming() {
        XCTAssertFalse(Challenge.isPurposeLongEnough("   reply to Sam        "))      // 12
        XCTAssertFalse(Challenge.isPurposeLongEnough("1234567890123456789"))          // 19
        XCTAssertTrue(Challenge.isPurposeLongEnough(" 12345678901234567890\n"))       // 20
    }

    // ---- settings changes --------------------------------------------------------

    private let base = Config(blocklist: ["a.com", "b.com"], alwaysBlocklist: ["c.com"])

    func testAddingSitesNeedsOnlyTheReflection() {
        var new = base
        new.blocklist.append("d.com")
        new.alwaysBlocklist.append("e.com")
        new.breakSettings.defaultDuration = "10m"
        XCTAssertEqual(Challenge.settingsStages(from: base, to: new), [.reflect])
        XCTAssertEqual(Challenge.settingsStages(from: base, to: base), [.reflect])
    }

    func testTidyingAnOldListToOneNamePerSiteIsNotAnUnblock() {
        let old = Config(blocklist: ["a.com", "www.a.com"], alwaysBlocklist: ["whatsapp.com", "web.whatsapp.com"])
        let tidy = Config(blocklist: ["a.com"], alwaysBlocklist: ["whatsapp.com"])
        XCTAssertEqual(Challenge.settingsStages(from: old, to: tidy), [.reflect])
        let removed = Config(blocklist: [], alwaysBlocklist: ["whatsapp.com"])
        XCTAssertEqual(Challenge.settingsStages(from: old, to: removed), [.reflect, .purpose, .acknowledge])
    }

    func testAnythingThatBlocksLessNeedsTheFullChallenge() {
        let full: [Challenge.Stage] = [.reflect, .purpose, .acknowledge]
        var new = base
        new.blocklist = ["a.com"]                       // a site removed
        XCTAssertEqual(Challenge.settingsStages(from: base, to: new), full)
        new = base
        new.alwaysBlocklist = []
        new.blocklist.append("c.com")                   // moved from "always" to "on schedule"
        XCTAssertEqual(Challenge.settingsStages(from: base, to: new), full)
        new = base
        new.schedule.workEnd = "17:00"                  // any change to the hours
        XCTAssertEqual(Challenge.settingsStages(from: base, to: new), full)
        new = base
        new.schedule.days = [0, 1, 2, 3]                // or the days
        XCTAssertEqual(Challenge.settingsStages(from: base, to: new), full)
    }

    // ---- Follow Schedule ----------------------------------------------------------

    private let workTime = localDate(2026, 6, 11, 12, 0)  // Thursday noon, inside the default schedule
    private let idleTime = localDate(2026, 6, 11, 20, 0)

    private func manual(_ mode: OverrideMode, expiresAt: Date? = nil) -> State {
        State(mode: mode, expiresAt: expiresAt)
    }

    func testDroppingAManualOnOutsideWorkHoursIsAnUnblock() {
        XCTAssertEqual(Challenge.followScheduleStages(config: base, state: manual(.on), now: idleTime),
                       [.reflect, .purpose, .acknowledge])
    }

    func testDroppingAManualOnThatTheScheduleCoversNeedsNoChallenge() {
        // During work hours the schedule blocks the same sites anyway.
        XCTAssertEqual(Challenge.followScheduleStages(config: base, state: manual(.on), now: workTime), [])
        // Outside them, nothing is lost if every site is on the always list too.
        let allAlways = Config(blocklist: ["c.com"], alwaysBlocklist: ["c.com"])
        XCTAssertEqual(Challenge.followScheduleStages(config: allAlways, state: manual(.on), now: idleTime), [])
    }

    func testFollowingTheScheduleFromABreakOrNoOverrideNeedsNoChallenge() {
        for now in [workTime, idleTime] {
            XCTAssertEqual(Challenge.followScheduleStages(config: base, state: manual(.off), now: now), [])
            XCTAssertEqual(Challenge.followScheduleStages(config: base, state: State(), now: now), [])
            XCTAssertEqual(Challenge.followScheduleStages(config: nil, state: manual(.off), now: now), [])
        }
        // A manual "on" that has already run out no longer blocks anything.
        XCTAssertEqual(Challenge.followScheduleStages(
            config: base, state: manual(.on, expiresAt: idleTime - 60), now: idleTime), [])
    }

    func testUnreadableSettingsWithAManualOnAskForEverything() {
        XCTAssertEqual(Challenge.followScheduleStages(config: nil, state: manual(.on), now: workTime),
                       [.reflect, .purpose, .acknowledge])
        var broken = base
        broken.schedule.workStart = "nonsense"
        XCTAssertEqual(Challenge.followScheduleStages(config: broken, state: manual(.on), now: workTime),
                       [.reflect, .purpose, .acknowledge])
    }

    func testFollowScheduleStagesReadTheFilesOnDisk() throws {
        let paths = makeInstalledLayout()
        try Config(blocklist: ["a.com"]).save(path: paths.configFile)
        try manual(.on).save(path: paths.stateFile)
        XCTAssertEqual(Challenge.followScheduleStages(paths: paths, now: idleTime),
                       [.reflect, .purpose, .acknowledge])
        XCTAssertEqual(Challenge.followScheduleStages(paths: paths, now: workTime), [])
        writeText(paths.configFile, "{broken")
        XCTAssertEqual(Challenge.followScheduleStages(paths: paths, now: workTime),
                       [.reflect, .purpose, .acknowledge])
    }

    // ---- typing: only the correct next character is accepted ----------------------

    private func allows(_ typed: String, at location: Int? = nil, length: Int = 0, _ replacement: String,
                        target: String = "I choose.") -> Bool {
        let range = NSRange(location: location ?? (typed as NSString).length, length: length)
        return Challenge.allowsEdit(typed: typed, range: range, replacement: replacement, target: target)
    }

    func testAcceptsTheCorrectNextCharacter() {
        XCTAssertTrue(allows("", "I"))
        XCTAssertTrue(allows("I", " "))
        XCTAssertTrue(allows("I choose", "."))
    }

    func testRejectsAWrongCharacter() {
        XCTAssertFalse(allows("", "i"))   // case matters
        XCTAssertFalse(allows("I", "c"))
    }

    func testRejectsSeveralCharactersAtOnce() {
        // A paste, a drop or an autocomplete — even when the text is right.
        XCTAssertFalse(allows("", "I choose."))
        XCTAssertFalse(allows("I", " c"))
    }

    func testRejectsTypingPastTheEnd() {
        XCTAssertFalse(allows("I choose.", "."))
    }

    func testRejectsEditsInTheMiddle() {
        XCTAssertFalse(allows("I ch", at: 1, "I"))             // insert in the middle
        XCTAssertFalse(allows("I ch", at: 3, length: 1, "h"))  // replace the last character
        XCTAssertFalse(allows("I ch", at: 0, length: 1, ""))   // delete from the start
    }

    func testAllowsDeletingFromTheEnd() {
        XCTAssertTrue(allows("I ch", at: 3, length: 1, ""))
        XCTAssertTrue(allows("I ch", at: 1, length: 3, ""))
    }

    func testCountsAnAccentedCharacterAsOneKeystroke() {
        XCTAssertTrue(allows("caf", "é", target: "café au lait"))
        XCTAssertTrue(allows("café", " ", target: "café au lait"))
    }
}
