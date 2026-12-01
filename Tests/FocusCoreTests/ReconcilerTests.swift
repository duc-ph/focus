import XCTest
@testable import FocusCore

final class ReconcilerTests: XCTestCase {
    private let workTime = localDate(2026, 6, 11, 12, 0)  // Thursday noon
    private let idleTime = localDate(2026, 6, 11, 20, 0)
    private let everyDay = Schedule(workStart: "09:00", workEnd: "18:00", days: Array(0...6))

    private var config: Config { Config(blocklist: ["example.com"], schedule: everyDay) }
    private var splitConfig: Config {
        Config(blocklist: ["scheduled.com"], alwaysBlocklist: ["always.com"], schedule: everyDay)
    }

    private func breakState(at now: Date, minutes: Double = 30) -> State {
        var state = State()
        state.setOverride(.off, expiresAt: now + minutes * 60, now: now)
        return state
    }

    // ---- decide --------------------------------------------------------------

    func testDecideFollowsSchedule() throws {
        let busy = try Reconciler.decide(config: config, state: State(), now: workTime)
        XCTAssertTrue(busy.blocked)
        XCTAssertEqual(busy.reason, .schedule)
        let idle = try Reconciler.decide(config: config, state: State(), now: idleTime)
        XCTAssertFalse(idle.blocked)
        XCTAssertEqual(idle.reason, .scheduleIdle)
    }

    func testDecideOverrideBeatsSchedule() throws {
        let off = try Reconciler.decide(config: config, state: breakState(at: workTime), now: workTime)
        XCTAssertFalse(off.blocked)
        XCTAssertEqual(off.reason, .overrideOff)

        var forced = State()
        forced.setOverride(.on, expiresAt: nil, now: idleTime)
        let on = try Reconciler.decide(config: config, state: forced, now: idleTime)
        XCTAssertTrue(on.blocked)
        XCTAssertEqual(on.reason, .overrideOn)
    }

    func testReasonTextMatchesThePythonEngine() {
        XCTAssertEqual(Reason.overrideOn.rawValue, "override:on")
        XCTAssertEqual(Reason.overrideOff.rawValue, "override:off")
        XCTAssertEqual(Reason.schedule.rawValue, "schedule")
        XCTAssertEqual(Reason.scheduleIdle.rawValue, "schedule-idle")
    }

    // ---- activeHosts: always-block vs schedule-block ---------------------------

    func testIdleKeepsAlwaysListOnly() throws {
        let active = try Reconciler.activeHosts(config: splitConfig, state: State(), now: idleTime)
        XCTAssertEqual(active.hosts, ["always.com", "www.always.com"])
        XCTAssertEqual(active.reason, .scheduleIdle)
    }

    func testWorkTimeBlocksBothLists() throws {
        let active = try Reconciler.activeHosts(config: splitConfig, state: State(), now: workTime)
        XCTAssertEqual(active.hosts, ["always.com", "www.always.com", "scheduled.com", "www.scheduled.com"])
        XCTAssertEqual(active.reason, .schedule)
    }

    func testBreakOpensEverythingIncludingAlwaysList() throws {
        let active = try Reconciler.activeHosts(config: splitConfig, state: breakState(at: workTime),
                                                now: workTime)
        XCTAssertEqual(active.hosts, [])
        XCTAssertEqual(active.reason, .overrideOff)
    }

    func testForceOnBlocksBothListsEvenWhenIdle() throws {
        var state = State()
        state.setOverride(.on, expiresAt: nil, now: idleTime)
        let active = try Reconciler.activeHosts(config: splitConfig, state: state, now: idleTime)
        XCTAssertEqual(active.hosts, ["always.com", "www.always.com", "scheduled.com", "www.scheduled.com"])
    }

    func testActiveHostsAreDeduplicatedAcrossLists() throws {
        let overlapping = Config(blocklist: ["a.com", "b.com"], alwaysBlocklist: ["b.com"], schedule: everyDay)
        let active = try Reconciler.activeHosts(config: overlapping, state: State(), now: workTime)
        XCTAssertEqual(active.hosts, ["b.com", "www.b.com", "a.com", "www.a.com"])
    }

    // ---- reconcile -----------------------------------------------------------

    func testBlocksDuringWorkAndRecordsIt() throws {
        let paths = makeInstalledLayout()
        let fake = FakeSystem()
        var state = State()
        let result = try Reconciler.reconcile(now: workTime, config: config, state: &state,
                                              paths: paths, system: fake.system)
        XCTAssertEqual(result, ReconcileResult(desiredBlocked: true, wasBlocked: false, changed: true,
                                               reason: .schedule))
        XCTAssertTrue(try HostsFile(path: paths.hostsFile).matches(["example.com", "www.example.com"]))
        XCTAssertEqual(fake.flushCount, 1)
        XCTAssertEqual(fake.logs, ["Blocked sites (schedule)"])
        XCTAssertEqual(State.load(path: paths.stateFile).lastApplied, "blocked")
    }

    func testTemporaryOffRevertsAfterExpiry() throws {
        let paths = makeInstalledLayout()
        let fake = FakeSystem()
        let hosts = HostsFile(path: paths.hostsFile)
        var state = State()
        _ = try Reconciler.reconcile(now: workTime, config: config, state: &state, paths: paths,
                                     system: fake.system)
        XCTAssertTrue(try hosts.isBlocked())

        state.setOverride(.off, expiresAt: workTime + 15 * 60, now: workTime)
        let opened = try Reconciler.reconcile(now: workTime, config: config, state: &state, paths: paths,
                                              system: fake.system)
        XCTAssertEqual(opened.reason, .overrideOff)
        XCTAssertFalse(opened.desiredBlocked)
        XCTAssertFalse(try hosts.isBlocked())  // temporarily open during work hours
        XCTAssertEqual(readText(paths.hostsFile), "127.0.0.1 localhost\n")
        XCTAssertEqual(fake.logs.last, "Unblocked sites (override:off)")

        // After expiry the schedule takes over again.
        _ = try Reconciler.reconcile(now: workTime + 16 * 60, config: config, state: &state, paths: paths,
                                     system: fake.system)
        XCTAssertTrue(try hosts.isBlocked())
        XCTAssertNil(state.mode)  // override pruned
        XCTAssertNil(State.load(path: paths.stateFile).mode)  // and the prune was saved
        XCTAssertEqual(fake.flushCount, 3)
    }

    func testBreakOpensAlwaysBlockedSitesInTheHostsFile() throws {
        let paths = makeInstalledLayout()
        let fake = FakeSystem()
        var state = State()
        _ = try Reconciler.reconcile(now: idleTime, config: splitConfig, state: &state, paths: paths,
                                     system: fake.system)
        XCTAssertTrue(readText(paths.hostsFile).contains("always.com"))

        state = breakState(at: idleTime)
        _ = try Reconciler.reconcile(now: idleTime, config: splitConfig, state: &state, paths: paths,
                                     system: fake.system)
        XCTAssertFalse(readText(paths.hostsFile).contains("always.com"))
    }

    func testBlocklistDriftReappliesWhileBlocked() throws {
        let paths = makeInstalledLayout()
        let fake = FakeSystem()
        var state = State()
        _ = try Reconciler.reconcile(now: workTime, config: config, state: &state, paths: paths,
                                     system: fake.system)

        let grown = Config(blocklist: ["example.com", "facebook.com"], schedule: everyDay)
        let result = try Reconciler.reconcile(now: workTime, config: grown, state: &state, paths: paths,
                                              system: fake.system)
        XCTAssertTrue(result.changed)
        XCTAssertTrue(result.wasBlocked)
        XCTAssertTrue(try HostsFile(path: paths.hostsFile).matches(Sites.hosts(for: ["example.com", "facebook.com"])))
        XCTAssertTrue(readText(paths.hostsFile).contains("127.0.0.1\tfacebook.com"))
    }

    func testNoChangeIsANoOp() throws {
        let paths = makeInstalledLayout()
        let fake = FakeSystem()
        var state = State()
        let result = try Reconciler.reconcile(now: idleTime, config: config, state: &state, paths: paths,
                                              system: fake.system)
        XCTAssertFalse(result.changed)
        XCTAssertFalse(try HostsFile(path: paths.hostsFile).isBlocked())
        XCTAssertEqual(fake.flushCount, 0)
        XCTAssertEqual(fake.logs, [])
        XCTAssertFalse(exists(paths.stateFile))  // nothing changed, nothing written

        // Same when already blocked and still supposed to be.
        _ = try Reconciler.reconcile(now: workTime, config: config, state: &state, paths: paths,
                                     system: fake.system)
        let again = try Reconciler.reconcile(now: workTime + 60, config: config, state: &state,
                                             paths: paths, system: fake.system)
        XCTAssertFalse(again.changed)
        XCTAssertEqual(fake.flushCount, 1)
    }

    func testIdleWritesAlwaysListButNotScheduledList() throws {
        let paths = makeInstalledLayout()
        var state = State()
        let result = try Reconciler.reconcile(now: idleTime, config: splitConfig, state: &state,
                                              paths: paths, system: FakeSystem().system)
        XCTAssertTrue(result.changed)
        let text = readText(paths.hostsFile)
        XCTAssertTrue(text.contains("always.com"))
        XCTAssertFalse(text.contains("scheduled.com"))
    }

    func testLookingAtTheStatusTouchesNothing() throws {
        // The app's read-only view says what should be blocked without doing it.
        let paths = makeInstalledLayout()
        try config.save(path: paths.configFile)
        let before = readText(paths.configFile)
        let status = try Status.current(paths: paths, now: workTime)
        XCTAssertEqual(status.activeSites, 1)
        XCTAssertEqual(status.blocking, .open)
        XCTAssertEqual(readText(paths.hostsFile), "127.0.0.1 localhost\n")
        XCTAssertFalse(exists(paths.stateFile))
        XCTAssertEqual(readText(paths.configFile), before)
    }

    // ---- tick ----------------------------------------------------------------

    func testTickLoadsConfigAndStateFromDisk() throws {
        let paths = makeInstalledLayout()
        try splitConfig.save(path: paths.configFile)
        try breakState(at: workTime).save(path: paths.stateFile)
        let fake = FakeSystem()

        let open = try Reconciler.tick(now: workTime, paths: paths, system: fake.system)
        XCTAssertEqual(open.reason, .overrideOff)
        XCTAssertFalse(try HostsFile(path: paths.hostsFile).isBlocked())

        let later = try Reconciler.tick(now: workTime + 31 * 60, paths: paths, system: fake.system)
        XCTAssertEqual(later.reason, .schedule)
        XCTAssertTrue(try HostsFile(path: paths.hostsFile).matches(["always.com", "www.always.com", "scheduled.com", "www.scheduled.com"]))
    }

    func testTickWithMalformedConfigThrowsAndLeavesHostsUntouched() throws {
        let paths = makeInstalledLayout()
        try config.save(path: paths.configFile)
        _ = try Reconciler.tick(now: workTime, paths: paths, system: FakeSystem().system)
        let blockedText = readText(paths.hostsFile)

        for bad in ["{not json", #"{"blocklist": ["x.com\n1.2.3.4 apple.com"]}"#, "[]"] {
            writeText(paths.configFile, bad)
            XCTAssertThrowsError(try Reconciler.tick(now: idleTime, paths: paths, system: FakeSystem().system)) { error in
                guard case FocusError.config = error else { return XCTFail("\(error)") }
            }
            XCTAssertEqual(readText(paths.hostsFile), blockedText)
        }
    }

    func testTickRefusesUntrustedDirectoriesAndLeavesHostsUntouched() throws {
        let paths = makeInstalledLayout()
        let fake = FakeSystem()
        fake.trust = .root  // the temp dir is not root-owned
        XCTAssertThrowsError(try Reconciler.tick(now: workTime, paths: paths, system: fake.system)) { error in
            guard case FocusError.insecurePath = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(readText(paths.hostsFile), "127.0.0.1 localhost\n")
    }
}
