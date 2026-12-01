import XCTest
@testable import FocusCore

final class StatusTests: XCTestCase {
    private let workTime = localDate(2026, 6, 11, 12, 0)  // Thursday noon

    func testStatusWithNothingInstalledUsesDefaults() throws {
        let dir = makeTempDir()
        let status = try Status.current(paths: testPaths(dir), now: workTime)
        XCTAssertEqual(status, Status(blocking: .open, overrideMode: nil, remainingSeconds: nil,
                                      reason: .schedule, workStart: "09:00", workEnd: "18:00",
                                      days: "weekdays", alwaysSites: 11, scheduledSites: 4,
                                      activeSites: 15, version: "2.0.0"))
        // Read-only: computing status creates nothing.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir), [])
    }

    func testSitesAreCountedByNameNotByAddress() throws {
        let paths = makeInstalledLayout()
        try Config(blocklist: ["a.com", "www.a.com"], alwaysBlocklist: ["facebook.com", "www.facebook.com"],
                   schedule: Schedule(days: Array(0...6))).save(path: paths.configFile)
        let status = try Status.current(paths: paths, now: workTime)
        XCTAssertEqual(status.alwaysSites, 1)
        XCTAssertEqual(status.scheduledSites, 1)
        XCTAssertEqual(status.activeSites, 2)
    }

    func testStatusDuringABreak() throws {
        let paths = makeInstalledLayout()
        try Config(blocklist: ["a.com", "b.com"], alwaysBlocklist: ["c.com"],
                   schedule: Schedule(workStart: "08:00", workEnd: "17:30", days: Array(0...6)))
            .save(path: paths.configFile)
        var state = State()
        state.setOverride(.off, expiresAt: workTime + 600, now: workTime)
        try state.save(path: paths.stateFile)

        let status = try Status.current(paths: paths, now: workTime + 0.5)
        XCTAssertEqual(status.blocking, .open)
        XCTAssertEqual(status.overrideMode, .off)
        XCTAssertEqual(status.remainingSeconds, 599)
        XCTAssertEqual(status.reason, .overrideOff)
        XCTAssertEqual(status.days, "every day")
        XCTAssertEqual(status.alwaysSites, 1)
        XCTAssertEqual(status.scheduledSites, 2)
        XCTAssertEqual(status.activeSites, 0)
    }

    func testStatusReportsBlockedFromTheHostsFile() throws {
        let paths = makeInstalledLayout()
        try HostsFile(path: paths.hostsFile).block(["x.com"])
        XCTAssertEqual(try Status.current(paths: paths, now: workTime).blocking, .blocked)
    }

    func testStatusIsUnknownWhenHostsFileCannotBeRead() throws {
        let paths = makeInstalledLayout()
        try Data([0xFF, 0xFE]).write(to: URL(fileURLWithPath: paths.hostsFile))
        XCTAssertEqual(try Status.current(paths: paths, now: workTime).blocking, .unknown)
    }

    func testStatusThrowsOnInvalidConfig() {
        let paths = makeInstalledLayout()
        writeText(paths.configFile, "{broken")
        XCTAssertThrowsError(try Status.current(paths: paths, now: workTime))
    }

    func testJSONHasTheShapeThePythonEngineEmitted() throws {
        let status = Status(blocking: .blocked, overrideMode: .on, remainingSeconds: 120,
                            reason: .overrideOn, workStart: "09:00", workEnd: "18:00",
                            days: "weekdays", alwaysSites: 2, scheduledSites: 3, activeSites: 5,
                            version: "2.0.0")
        let json = status.json()
        XCTAssertFalse(json.contains("\n"))
        let root = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! NSDictionary
        let expected: NSDictionary = [
            "status": "blocked",
            "override": ["mode": "on", "remaining_seconds": 120],
            "reason": "override:on",
            "schedule": ["work_start": "09:00", "work_end": "18:00", "days": "weekdays"],
            "always_sites": 2,
            "scheduled_sites": 3,
            "active_sites": 5,
            "version": "2.0.0",
        ]
        XCTAssertEqual(root, expected)

        var idle = status
        idle.overrideMode = nil
        idle.remainingSeconds = nil
        let idleRoot = try JSONSerialization.jsonObject(with: Data(idle.json().utf8)) as! NSDictionary
        let expectedOverride: NSDictionary = ["mode": NSNull(), "remaining_seconds": NSNull()]
        XCTAssertEqual(idleRoot["override"] as? NSDictionary, expectedOverride)
    }

    func testVersionLivesInOnePlace() {
        XCTAssertEqual(focusVersion, "2.0.0")
    }

    func testReflectionParagraphs() {
        XCTAssertEqual(Reflections.paragraphs.count, 11)
        XCTAssertTrue(Reflections.paragraphs[0].hasPrefix("Social media rarely gives back as much as it takes."))
        XCTAssertTrue(Reflections.paragraphs[10].hasSuffix("If I remove the block, I accept responsibility for those consequences."))
        XCTAssertTrue(Reflections.paragraphs.allSatisfy { $0.count > 200 && !$0.contains("\n") })
        XCTAssertTrue(Reflections.paragraphs.contains(Reflections.random()))
    }

    // ---- the lines the menu shows ----------------------------------------------

    private func status(_ blocking: Status.Blocking, _ mode: OverrideMode? = nil, remaining: Int? = nil,
                        reason: Reason = .schedule, scheduled: Int = 4, active: Int = 15) -> Status {
        Status(blocking: blocking, overrideMode: mode, remainingSeconds: remaining, reason: reason,
               workStart: "09:00", workEnd: "18:00", days: "weekdays", alwaysSites: 11,
               scheduledSites: scheduled, activeSites: active, version: "2.0.0")
    }

    func testHeadlineSaysWhatIsHappeningInPlainWords() {
        XCTAssertEqual(status(.blocked).headline, "Blocking 15 sites — work hours")
        XCTAssertEqual(status(.blocked, reason: .scheduleIdle, active: 11).headline,
                       "Blocking 11 sites — outside work hours")
        XCTAssertEqual(status(.blocked, active: 1).headline, "Blocking 1 site — work hours")
        XCTAssertEqual(status(.open, reason: .scheduleIdle, active: 0).headline, "Nothing is blocked right now")
        XCTAssertEqual(status(.unknown).headline, "State unknown")
    }

    func testHeadlineSaysWhenBlockingWasSwitchedByHand() {
        XCTAssertEqual(status(.blocked, .on).headline, "Blocking 15 sites — turned on by you")
        XCTAssertEqual(status(.blocked, .on, remaining: 300).headline, "Blocking 15 sites — for 5m more")
        XCTAssertEqual(status(.open, .off, active: 0).headline, "Blocking is turned off")
        XCTAssertEqual(status(.open, .off, remaining: 1800, active: 0).headline, "On a break — 30m left")
    }

    func testHeadlineRoundsTimeLeftUpAndNeverShowsZero() {
        XCTAssertEqual(status(.open, .off, remaining: 1).headline, "On a break — 1m left")
        XCTAssertEqual(status(.open, .off, remaining: 61).headline, "On a break — 2m left")
        XCTAssertEqual(status(.open, .off, remaining: 3600).headline, "On a break — 1h left")
        XCTAssertEqual(status(.open, .off, remaining: 5400).headline, "On a break — 1h 30m left")
    }

    func testDetailLine() {
        XCTAssertEqual(status(.blocked).detail, "09:00–18:00, weekdays · 11 always + 4 scheduled")
    }

    // ---- which actions the menu offers -----------------------------------------

    func testWhileBlockingOnScheduleTheMenuOffersOnlyWaysToOpen() {
        XCTAssertEqual(status(.blocked).actions, [.takeBreak, .turnOff])
    }

    func testOutsideWorkHoursTheMenuAlsoOffersToBlockTheScheduledSites() {
        XCTAssertEqual(status(.blocked, reason: .scheduleIdle, active: 11).actions,
                       [.blockEverything, .takeBreak, .turnOff])
        // With no scheduled sites there is nothing more to block.
        XCTAssertEqual(status(.blocked, reason: .scheduleIdle, scheduled: 0, active: 11).actions,
                       [.takeBreak, .turnOff])
        // With nothing blocked there is nothing to open.
        XCTAssertEqual(status(.open, reason: .scheduleIdle, active: 0).actions, [.blockEverything])
    }

    func testOnABreakTheOnlyActionIsToEndIt() {
        XCTAssertEqual(status(.open, .off, remaining: 600, reason: .overrideOff, active: 0).actions, [.endBreak])
    }

    func testTurnedOffTheOnlyActionIsToTurnBackOn() {
        XCTAssertEqual(status(.open, .off, reason: .overrideOff, active: 0).actions, [.turnBackOn])
    }

    func testTurnedOnByHandTheMenuOffersTheWayBackToTheSchedule() {
        XCTAssertEqual(status(.blocked, .on, reason: .overrideOn).actions,
                       [.takeBreak, .turnOff, .backToSchedule])
    }

    func testEveryActionHasAMenuTitle() {
        XCTAssertEqual(Status.Action.blockEverything.title, "Block Scheduled Sites Now")
        XCTAssertEqual(Status.Action.takeBreak.title, "Take a Break")
        XCTAssertEqual(Status.Action.turnOff.title, "Turn Off Blocking…")
        XCTAssertEqual(Status.Action.endBreak.title, "End Break Now")
        XCTAssertEqual(Status.Action.turnBackOn.title, "Turn Blocking Back On")
        XCTAssertEqual(Status.Action.backToSchedule.title, "Go Back to the Schedule")
    }

    // ---- the countdown next to the menu-bar icon --------------------------------

    func testTheMenuBarShowsTheTimeLeftOnlyDuringABreak() {
        XCTAssertEqual(status(.open, .off, remaining: 720).menuBarText, "12m")
        XCTAssertNil(status(.open, .off).menuBarText)
        XCTAssertNil(status(.blocked).menuBarText)
        XCTAssertNil(status(.blocked, .on, remaining: 300).menuBarText)
    }
}
