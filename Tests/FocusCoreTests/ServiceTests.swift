import XCTest
@testable import FocusCore

final class ServiceTests: XCTestCase {
    private let fm = FileManager.default

    /// A temp machine: hosts file, an empty LaunchDaemons dir, and a fake
    /// "running executable" for install to copy. Nothing under baseDir yet.
    private func makeMachine() -> (paths: Paths, fake: FakeSystem) {
        let dir = makeTempDir()
        let paths = testPaths(dir)
        try! fm.createDirectory(atPath: dir + "/LaunchDaemons", withIntermediateDirectories: false,
                                attributes: [.posixPermissions: 0o755])
        writeText(paths.hostsFile, "127.0.0.1 localhost\n")
        let fake = FakeSystem()
        fake.executablePath = dir + "/Focus.app-focus-helper"
        writeText(fake.executablePath, "#!/bin/sh\necho helper\n")
        return (paths, fake)
    }

    private func parsePlist(_ text: String) throws -> NSDictionary {
        try PropertyListSerialization.propertyList(from: Data(text.utf8), format: nil) as! NSDictionary
    }

    // ---- plist ---------------------------------------------------------------

    func testPlistRunsTheHelperTickEveryMinute() throws {
        let plist = try parsePlist(Service.renderPlist(paths: .production))
        let expected: NSDictionary = [
            "Label": "com.ducpham.focus.daemon",
            "ProgramArguments": ["/Library/focus/bin/focus-helper", "tick"],
            "StartInterval": 60,
            "RunAtLoad": true,
            "StandardOutPath": "/Library/focus/var/daemon.out.log",
            "StandardErrorPath": "/Library/focus/var/daemon.err.log",
            "ProcessType": "Background",
        ]
        XCTAssertEqual(plist, expected)
    }

    func testPlistEscapesXMLCharactersInPaths() throws {
        let paths = Paths(baseDir: "/tmp/a&b<c>", hostsFile: "/etc/hosts", plistFile: "/tmp/x.plist")
        let plist = try parsePlist(Service.renderPlist(paths: paths))
        XCTAssertEqual(plist["ProgramArguments"] as? [String], ["/tmp/a&b<c>/bin/focus-helper", "tick"])
    }

    // ---- installedHelperPath ---------------------------------------------------

    func testInstalledHelperPathAfterInstall() throws {
        let (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        XCTAssertEqual(Service.installedHelperPath(plist: paths.plistFile, trust: testTrust), paths.helperFile)
    }

    func testInstalledHelperPathRequiresRootOwnership() throws {
        // Everything here is owned by the test user, so real root trust says no.
        let (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        XCTAssertNil(Service.installedHelperPath(plist: paths.plistFile, trust: .root))
        XCTAssertNil(Service.installedHelperPath(plist: paths.plistFile))  // default is root trust
    }

    func testInstalledHelperPathNilWhenNotInstalled() {
        let (paths, _) = makeMachine()
        XCTAssertNil(Service.installedHelperPath(plist: paths.plistFile, trust: testTrust))
    }

    func testInstalledHelperPathRejectsSymlinkedPlist() throws {
        let (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        let link = paths.plistFile + ".link"
        try fm.createSymbolicLink(atPath: link, withDestinationPath: paths.plistFile)
        XCTAssertNil(Service.installedHelperPath(plist: link, trust: testTrust))
    }

    func testInstalledHelperPathRejectsWritablePlist() throws {
        let (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        for bits in [0o664, 0o646] {
            chmod(paths.plistFile, mode_t(bits))
            XCTAssertNil(Service.installedHelperPath(plist: paths.plistFile, trust: testTrust), "\(bits)")
        }
    }

    func testInstalledHelperPathRejectsWritablePlistDirectory() throws {
        let (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        chmod((paths.plistFile as NSString).deletingLastPathComponent, 0o777)
        XCTAssertNil(Service.installedHelperPath(plist: paths.plistFile, trust: testTrust))
    }

    func testInstalledHelperPathRejectsUnsafeHelper() throws {
        // Helper replaced by a symlink.
        var (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        try fm.removeItem(atPath: paths.helperFile)
        try fm.createSymbolicLink(atPath: paths.helperFile, withDestinationPath: fake.executablePath)
        XCTAssertNil(Service.installedHelperPath(plist: paths.plistFile, trust: testTrust))

        // Helper missing.
        try fm.removeItem(atPath: paths.helperFile)
        XCTAssertNil(Service.installedHelperPath(plist: paths.plistFile, trust: testTrust))

        // Helper writable by others.
        (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        chmod(paths.helperFile, 0o777)
        XCTAssertNil(Service.installedHelperPath(plist: paths.plistFile, trust: testTrust))

        // Helper's directory writable by others (the file could be swapped).
        (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        chmod(paths.helperDir, 0o775)
        XCTAssertNil(Service.installedHelperPath(plist: paths.plistFile, trust: testTrust))
    }

    func testInstalledHelperPathRejectsUnexpectedPlistContents() throws {
        let (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        let helper = paths.helperFile
        let badArguments: [[String]] = [
            ["/usr/bin/python3", "-I", "/Library/focus/lib/focus_daemon.py", "tick"],  // old Python daemon
            [helper],
            [helper, "off"],
            [helper, "tick", "extra"],
            ["bin/focus-helper", "tick"],
            [],
        ]
        for arguments in badArguments {
            let body: NSDictionary = ["Label": Paths.launchdLabel, "ProgramArguments": arguments]
            let data = try PropertyListSerialization.data(fromPropertyList: body, format: .xml, options: 0)
            try FileSafety.atomicWrite(paths.plistFile, data, mode: 0o644)
            XCTAssertNil(Service.installedHelperPath(plist: paths.plistFile, trust: testTrust), "\(arguments)")
        }
        try FileSafety.atomicWrite(paths.plistFile, Data("not a plist".utf8), mode: 0o644)
        XCTAssertNil(Service.installedHelperPath(plist: paths.plistFile, trust: testTrust))
    }

    // ---- install ---------------------------------------------------------------

    func testInstallSetsUpEverything() throws {
        let (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)

        for dir in [paths.baseDir, paths.configDir, paths.stateDir, paths.helperDir] {
            XCTAssertEqual(mode(dir), 0o755, dir)
        }
        // The running executable was copied to the helper path.
        XCTAssertEqual(readText(paths.helperFile), "#!/bin/sh\necho helper\n")
        XCTAssertEqual(mode(paths.helperFile), 0o755)
        // A default config was seeded.
        XCTAssertEqual(try Config.load(path: paths.configFile), Config.firstInstall)
        XCTAssertTrue(exists(paths.configFile))
        // The plist was written and the daemon (re)loaded.
        XCTAssertEqual(readText(paths.plistFile), Service.renderPlist(paths: paths))
        XCTAssertEqual(mode(paths.plistFile), 0o644)
        XCTAssertEqual(fake.launchctlCalls, [["bootout", "system", paths.plistFile],
                                             ["bootstrap", "system", paths.plistFile]])
    }

    func testInstallKeepsAnExistingConfig() throws {
        let (paths, fake) = makeMachine()
        try FileSafety.ensureDirs(paths, trust: testTrust)
        try Config(blocklist: ["mine.com"]).save(path: paths.configFile)
        try Service.install(paths: paths, system: fake.system)
        XCTAssertEqual(try Config.load(path: paths.configFile).blocklist, ["mine.com"])
    }

    func testInstallUpgradesAnOlderHelper() throws {
        let (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        writeText(fake.executablePath, "new version")
        try Service.install(paths: paths, system: fake.system)
        XCTAssertEqual(readText(paths.helperFile), "new version")
        XCTAssertEqual(mode(paths.helperFile), 0o755)
    }

    func testInstallRunFromTheInstalledHelperKeepsIt() throws {
        let (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        fake.executablePath = paths.helperFile
        try Service.install(paths: paths, system: fake.system)
        XCTAssertEqual(readText(paths.helperFile), "#!/bin/sh\necho helper\n")
    }

    func testInstallRemovesTheLegacyPythonCopy() throws {
        let (paths, fake) = makeMachine()
        try fm.createDirectory(atPath: paths.legacyLibDir + "/focus_blocker", withIntermediateDirectories: true)
        writeText(paths.legacyLibDir + "/focus_daemon.py", "print('old')")
        writeText(paths.legacyLibDir + "/focus_blocker/cli.py", "print('old')")
        try Service.install(paths: paths, system: fake.system)
        XCTAssertFalse(exists(paths.legacyLibDir))
    }

    func testInstallRemovesALegacySymlinkWithoutFollowingIt() throws {
        let (paths, fake) = makeMachine()
        let outside = makeTempDir()
        writeText(outside + "/precious.txt", "keep me")
        try fm.createDirectory(atPath: paths.baseDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: paths.legacyLibDir, withDestinationPath: outside)
        try Service.install(paths: paths, system: fake.system)
        XCTAssertFalse(exists(paths.legacyLibDir))
        XCTAssertEqual(readText(outside + "/precious.txt"), "keep me")
    }

    func testInstallFailsWhenLaunchdRefusesTheDaemon() {
        let (paths, fake) = makeMachine()
        fake.launchctlStatus["bootstrap"] = 5
        XCTAssertThrowsError(try Service.install(paths: paths, system: fake.system)) { error in
            guard case FocusError.io = error else { return XCTFail("\(error)") }
        }
    }

    func testInstallRetriesWhileTheOldDaemonIsStillUnloading() throws {
        let (paths, fake) = makeMachine()
        fake.bootstrapFailuresFirst = 2
        try Service.install(paths: paths, system: fake.system)
        let bootstrap = ["bootstrap", "system", paths.plistFile]
        XCTAssertEqual(fake.launchctlCalls, [["bootout", "system", paths.plistFile],
                                             bootstrap, bootstrap, bootstrap])
        XCTAssertEqual(fake.pauses.count, 2)
    }

    func testInstallGivesUpAfterFiveAttempts() {
        let (paths, fake) = makeMachine()
        fake.launchctlStatus["bootstrap"] = 5
        XCTAssertThrowsError(try Service.install(paths: paths, system: fake.system))
        XCTAssertEqual(fake.launchctlCalls.filter { $0.first == "bootstrap" }.count, 5)
        XCTAssertEqual(fake.pauses.count, 4)
    }

    func testInstallIgnoresBootoutFailure() throws {
        let (paths, fake) = makeMachine()
        fake.launchctlStatus["bootout"] = 3  // "not loaded" on a first install
        try Service.install(paths: paths, system: fake.system)
    }

    func testInstallRefusesUntrustedLocationAndDoesNothing() {
        let (paths, fake) = makeMachine()
        fake.trust = .root
        XCTAssertThrowsError(try Service.install(paths: paths, system: fake.system)) { error in
            guard case FocusError.insecurePath = error else { return XCTFail("\(error)") }
        }
        XCTAssertFalse(exists(paths.baseDir))
        XCTAssertFalse(exists(paths.plistFile))
        XCTAssertEqual(fake.launchctlCalls, [])
    }

    func testInstallFailsCleanlyWhenTheExecutableIsMissing() {
        let (paths, fake) = makeMachine()
        fake.executablePath = "/nonexistent/focus-helper"
        XCTAssertThrowsError(try Service.install(paths: paths, system: fake.system))
        XCTAssertFalse(exists(paths.plistFile))
        XCTAssertEqual(fake.launchctlCalls, [])
    }

    // ---- uninstall ---------------------------------------------------------------

    /// Installed, blocked, with an active override and log files.
    private func makeInstalledMachine() throws -> (paths: Paths, fake: FakeSystem) {
        let (paths, fake) = makeMachine()
        try Service.install(paths: paths, system: fake.system)
        try HostsFile(path: paths.hostsFile).block(["x.com"])
        var state = State(lastApplied: "blocked")
        state.setOverride(.on, expiresAt: nil, now: localDate(2026, 6, 11, 12))
        try state.save(path: paths.stateFile)
        for log in [paths.logFile, paths.daemonOutLog, paths.daemonErrLog] { writeText(log, "log\n") }
        fake.launchctlCalls = []
        fake.flushCount = 0
        return (paths, fake)
    }

    func testUninstallRemovesDaemonAndUnblocksButKeepsSettings() throws {
        let (paths, fake) = try makeInstalledMachine()
        let removed = try Service.uninstall(paths: paths, system: fake.system, purge: false)

        XCTAssertEqual(fake.launchctlCalls, [["bootout", "system", paths.plistFile]])
        XCTAssertFalse(exists(paths.plistFile))
        XCTAssertEqual(readText(paths.hostsFile), "127.0.0.1 localhost\n")
        XCTAssertNil(State.load(path: paths.stateFile).mode)
        XCTAssertEqual(fake.flushCount, 1)
        XCTAssertEqual(removed, [paths.plistFile])
        XCTAssertTrue(exists(paths.configFile))
        XCTAssertTrue(exists(paths.helperFile))
    }

    func testUninstallThatCannotUnblockLeavesTheDaemonInPlace() throws {
        // Otherwise the Mac would stay blocked with no daemon to end it and
        // an app that believes nothing is installed.
        let (paths, fake) = try makeInstalledMachine()
        try Data([0x23, 0xFF, 0xFE, 0x0A]).write(to: URL(fileURLWithPath: paths.hostsFile))  // not UTF-8

        XCTAssertThrowsError(try Service.uninstall(paths: paths, system: fake.system, purge: true))
        XCTAssertEqual(fake.launchctlCalls, [], "the daemon must not have been stopped")
        XCTAssertEqual(Service.installedHelperPath(plist: paths.plistFile, trust: testTrust), paths.helperFile)
        XCTAssertTrue(exists(paths.configFile))
        XCTAssertEqual(State.load(path: paths.stateFile).mode, .on)
    }

    func testUninstallWhenNothingIsInstalledIsHarmless() throws {
        let (paths, fake) = makeMachine()
        let removed = try Service.uninstall(paths: paths, system: fake.system, purge: true)
        XCTAssertEqual(removed, [])
        XCTAssertFalse(exists(paths.baseDir))
        XCTAssertEqual(readText(paths.hostsFile), "127.0.0.1 localhost\n")
    }

    func testUninstallWorksEvenWithABrokenConfig() throws {
        let (paths, fake) = try makeInstalledMachine()
        writeText(paths.configFile, "{broken")
        _ = try Service.uninstall(paths: paths, system: fake.system, purge: false)
        XCTAssertEqual(readText(paths.hostsFile), "127.0.0.1 localhost\n")
    }

    func testPurgeDeletesEverythingFocusCreated() throws {
        let (paths, fake) = try makeInstalledMachine()
        try fm.createDirectory(atPath: paths.legacyLibDir, withIntermediateDirectories: false)
        writeText(paths.legacyLibDir + "/focus_daemon.py", "old")

        let removed = try Service.uninstall(paths: paths, system: fake.system, purge: true)

        XCTAssertFalse(exists(paths.baseDir))
        XCTAssertFalse(exists(paths.plistFile))
        XCTAssertEqual(readText(paths.hostsFile), "127.0.0.1 localhost\n")
        for path in [paths.plistFile, paths.configFile, paths.stateFile, paths.logFile,
                     paths.daemonOutLog, paths.daemonErrLog, paths.helperFile, paths.legacyLibDir,
                     paths.configDir, paths.stateDir, paths.helperDir, paths.baseDir] {
            XCTAssertTrue(removed.contains(path), "should report removing \(path)")
        }
    }

    func testPurgeLeavesFilesItDoesNotOwn() throws {
        let (paths, fake) = try makeInstalledMachine()
        writeText(paths.stateDir + "/notes.txt", "mine")
        _ = try Service.uninstall(paths: paths, system: fake.system, purge: true)
        XCTAssertEqual(readText(paths.stateDir + "/notes.txt"), "mine")
        XCTAssertFalse(exists(paths.stateFile))
        XCTAssertFalse(exists(paths.configDir))
        XCTAssertTrue(exists(paths.baseDir))
    }

    func testPurgeRemovesASymlinkedFileWithoutTouchingItsTarget() throws {
        let (paths, fake) = try makeInstalledMachine()
        let outside = makeTempDir() + "/precious.json"
        writeText(outside, "keep me")
        try fm.removeItem(atPath: paths.configFile)
        try fm.createSymbolicLink(atPath: paths.configFile, withDestinationPath: outside)
        _ = try Service.uninstall(paths: paths, system: fake.system, purge: true)
        XCTAssertFalse(exists(paths.configFile))
        XCTAssertEqual(readText(outside), "keep me")
    }

    func testPurgeNeverFollowsASymlinkedDirectory() throws {
        let (paths, fake) = try makeInstalledMachine()
        // Swap the state dir for a symlink to somewhere holding same-named files.
        let outside = makeTempDir()
        writeText(outside + "/state.json", "{\"override\": {\"mode\": \"on\"}}")
        writeText(outside + "/focus.log", "keep me")
        try fm.removeItem(atPath: paths.stateDir)
        try fm.createSymbolicLink(atPath: paths.stateDir, withDestinationPath: outside)

        XCTAssertThrowsError(try Service.uninstall(paths: paths, system: fake.system, purge: true)) { error in
            guard case FocusError.insecurePath = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(readText(outside + "/state.json"), "{\"override\": {\"mode\": \"on\"}}")
        XCTAssertEqual(readText(outside + "/focus.log"), "keep me")
        // The daemon and the block are still gone.
        XCTAssertFalse(exists(paths.plistFile))
        XCTAssertEqual(readText(paths.hostsFile), "127.0.0.1 localhost\n")
    }
}
