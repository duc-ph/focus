import XCTest
@testable import FocusCore

final class HelperCLITests: XCTestCase {
    private let workTime = localDate(2026, 6, 11, 12, 0)  // Thursday noon, inside default schedule
    private let idleTime = localDate(2026, 6, 11, 20, 0)

    /// One fake machine plus captured stdout/stderr.
    private final class Machine {
        let paths: Paths
        let fake = FakeSystem()
        var out: [String] = []
        var err: [String] = []

        init() {
            let dir = makeTempDir()
            paths = testPaths(dir)
            try! FileManager.default.createDirectory(atPath: dir + "/LaunchDaemons",
                                                     withIntermediateDirectories: false,
                                                     attributes: [.posixPermissions: 0o755])
            writeText(paths.hostsFile, "127.0.0.1 localhost\n")
            fake.executablePath = dir + "/bundled-helper"
            writeText(fake.executablePath, "helper binary")
        }

        func run(_ arguments: String..., root: Bool = true, now: Date) -> Int32 {
            HelperCLI.run(arguments: arguments, isRoot: root, paths: paths, system: fake.system, now: now,
                          out: { self.out.append($0) }, err: { self.err.append($0) })
        }

        /// import-config with the digest of what is in the file right now.
        func importConfig(_ file: String, now: Date) -> Int32 {
            run("import-config", file, "--sha256", sha256(ofFile: file), now: now)
        }

        var isBlocked: Bool { try! HostsFile(path: paths.hostsFile).isBlocked() }
        var state: State { State.load(path: paths.stateFile) }
    }

    // ---- commands anyone may run -------------------------------------------------

    func testVersion() {
        let machine = Machine()
        XCTAssertEqual(machine.run("--version", root: false, now: workTime), 0)
        XCTAssertEqual(machine.out, ["focus 2.0.0"])
        // The app reads the same line back to decide whether to offer Update….
        XCTAssertEqual(Setup.parseVersion(machine.out[0] + "\n"), focusVersion)
    }

    func testErrorsCarryThePrefixTheAppLooksFor() {
        let machine = Machine()
        XCTAssertEqual(machine.run("off", "--for", "soon", now: workTime), 1)
        XCTAssertEqual(HelperCLI.errorPrefix, "focus: error: ")
        // The way osascript reports a failed helper back to the app.
        let reported = "0:99: execution error: \(machine.err[0]) (1)\n"
        XCTAssertEqual(AdminPrompt.outcome(exitStatus: 1, errorOutput: reported),
                       .failed("invalid duration: 'soon' (try '30m', '2h', '1h30m', or '45s')"))
    }

    func testStatusWorksWithoutRootAndPrintsJSON() throws {
        let machine = Machine()
        XCTAssertEqual(machine.run("status", root: false, now: workTime), 0)
        XCTAssertEqual(machine.out.count, 1)
        let root = try JSONSerialization.jsonObject(with: Data(machine.out[0].utf8)) as! [String: Any]
        XCTAssertEqual(root["status"] as? String, "open")
        XCTAssertEqual(root["reason"] as? String, "schedule")
        XCTAssertEqual(root["version"] as? String, "2.0.0")
        XCTAssertFalse(exists(machine.paths.baseDir))  // read-only
    }

    func testStatusReportsABrokenConfigAsAnError() {
        let machine = Machine()
        try! FileSafety.ensureDirs(machine.paths, trust: testTrust)
        writeText(machine.paths.configFile, "{broken")
        XCTAssertEqual(machine.run("status", root: false, now: workTime), 1)
        XCTAssertTrue(machine.err[0].hasPrefix("focus: error: "))
        XCTAssertEqual(machine.out, [])
    }

    // ---- the root gate -------------------------------------------------------------

    func testEveryMutatingCommandIsRefusedWithoutRoot() {
        let commands: [[String]] = [
            ["tick"], ["on"], ["on", "--for", "30m"], ["off"], ["off", "--for", "30m"], ["auto"],
            ["import-config", "/tmp/whatever.json", "--sha256", String(repeating: "0", count: 64)], ["install"], ["uninstall"], ["uninstall", "--purge"],
        ]
        for arguments in commands {
            let machine = Machine()
            try! HostsFile(path: machine.paths.hostsFile).block(["x.com"])
            let before = readText(machine.paths.hostsFile)
            let status = HelperCLI.run(arguments: arguments, isRoot: false, paths: machine.paths,
                                       system: machine.fake.system, now: workTime,
                                       out: { machine.out.append($0) }, err: { machine.err.append($0) })
            XCTAssertEqual(status, 1, "\(arguments)")
            XCTAssertEqual(machine.err.count, 1, "\(arguments)")
            XCTAssertTrue(machine.err[0].hasPrefix("focus: error: "), "\(arguments)")
            XCTAssertTrue(machine.err[0].contains("root"), "\(arguments)")
            XCTAssertEqual(machine.out, [])
            XCTAssertEqual(readText(machine.paths.hostsFile), before, "\(arguments)")
            XCTAssertFalse(exists(machine.paths.baseDir), "\(arguments)")
            XCTAssertEqual(machine.fake.launchctlCalls, [], "\(arguments)")
        }
    }

    // ---- argument parsing ------------------------------------------------------------

    func testParsesEveryCommand() throws {
        XCTAssertEqual(try HelperCommand.parse(["tick"]), .tick)
        XCTAssertEqual(try HelperCommand.parse(["on"]), .on(duration: nil))
        XCTAssertEqual(try HelperCommand.parse(["on", "--for", "2h"]), .on(duration: "2h"))
        XCTAssertEqual(try HelperCommand.parse(["off"]), .off(duration: nil))
        XCTAssertEqual(try HelperCommand.parse(["off", "--for", "30m"]), .off(duration: "30m"))
        XCTAssertEqual(try HelperCommand.parse(["auto"]), .auto)
        let digest = String(repeating: "0123456789abcdef", count: 4)
        XCTAssertEqual(try HelperCommand.parse(["import-config", "/tmp/c.json", "--sha256", digest]),
                       .importConfig(file: "/tmp/c.json", sha256: digest))
        XCTAssertEqual(try HelperCommand.parse(["install"]), .install)
        XCTAssertEqual(try HelperCommand.parse(["uninstall"]), .uninstall(purge: false))
        XCTAssertEqual(try HelperCommand.parse(["uninstall", "--purge"]), .uninstall(purge: true))
        XCTAssertEqual(try HelperCommand.parse(["status"]), .status)
        XCTAssertEqual(try HelperCommand.parse(["--version"]), .version)
    }

    func testBadCommandLinesAreUsageErrors() {
        let bad: [[String]] = [
            [], ["bogus"], ["on", "--for"], ["on", "--bogus"], ["on", "30m"], ["off", "--for", "30m", "x"],
            ["import-config"], ["import-config", "a", "b"],
            ["import-config", "a"],  // the digest is mandatory
            ["import-config", "a", "--sha256"], ["import-config", "a", "--sha256", "abc123"],
            ["import-config", "a", "--sha256", String(repeating: "g", count: 64)],
            ["import-config", "a", "--sha256", String(repeating: "A", count: 64)],
            ["import-config", "a", "--md5", String(repeating: "0", count: 64)], ["tick", "extra"], ["auto", "--for", "1h"],
            ["uninstall", "--force"], ["status", "--json"], ["install", "--interval", "5"],
        ]
        for arguments in bad {
            let machine = Machine()
            let status = HelperCLI.run(arguments: arguments, isRoot: true, paths: machine.paths,
                                       system: machine.fake.system, now: workTime,
                                       out: { machine.out.append($0) }, err: { machine.err.append($0) })
            XCTAssertEqual(status, 2, "\(arguments)")
            XCTAssertTrue(machine.err.first?.hasPrefix("focus: error: ") ?? false, "\(arguments)")
            XCTAssertFalse(exists(machine.paths.baseDir), "\(arguments)")
        }
    }

    // ---- on / off / auto ---------------------------------------------------------------

    func testOnBlocksImmediatelyEvenOutsideWorkHours() {
        let machine = Machine()
        XCTAssertEqual(machine.run("on", now: idleTime), 0)
        XCTAssertTrue(machine.isBlocked)
        XCTAssertEqual(machine.state.mode, .on)
        XCTAssertNil(machine.state.expiresAt)
        XCTAssertEqual(machine.state.lastApplied, "blocked")
        XCTAssertEqual(machine.err, [])
    }

    func testOnForADurationSetsAnExpiry() {
        let machine = Machine()
        XCTAssertEqual(machine.run("on", "--for", "2h", now: idleTime), 0)
        XCTAssertEqual(machine.state.expiresAt, idleTime + 7200)
    }

    func testOffForADurationUnblocksThenTickRestoresTheSchedule() {
        let machine = Machine()
        XCTAssertEqual(machine.run("tick", now: workTime), 0)
        XCTAssertTrue(machine.isBlocked)

        XCTAssertEqual(machine.run("off", "--for", "30m", now: workTime), 0)
        XCTAssertFalse(machine.isBlocked)
        XCTAssertEqual(machine.state.mode, .off)
        XCTAssertEqual(machine.state.expiresAt, workTime + 1800)

        XCTAssertEqual(machine.run("tick", now: workTime + 1799), 0)
        XCTAssertFalse(machine.isBlocked)
        XCTAssertEqual(machine.run("tick", now: workTime + 1800), 0)
        XCTAssertTrue(machine.isBlocked)
        XCTAssertNil(machine.state.mode)
    }

    func testOffWithoutADurationStaysOffUntilChanged() {
        let machine = Machine()
        XCTAssertEqual(machine.run("off", now: workTime), 0)
        XCTAssertEqual(machine.run("tick", now: workTime + 7 * 86400), 0)
        XCTAssertFalse(machine.isBlocked)
        XCTAssertEqual(machine.state.mode, .off)
    }

    func testInvalidDurationChangesNothing() {
        let machine = Machine()
        XCTAssertEqual(machine.run("off", "--for", "soon", now: workTime), 1)
        XCTAssertTrue(machine.err[0].hasPrefix("focus: error: invalid duration"))
        XCTAssertFalse(exists(machine.paths.stateFile))
    }

    func testAutoClearsTheOverrideAndFollowsTheSchedule() {
        let machine = Machine()
        XCTAssertEqual(machine.run("off", now: workTime), 0)
        XCTAssertFalse(machine.isBlocked)
        XCTAssertEqual(machine.run("auto", now: workTime), 0)
        XCTAssertTrue(machine.isBlocked)
        XCTAssertNil(machine.state.mode)
        XCTAssertEqual(machine.state.updatedAt, workTime)
    }

    // ---- import-config -------------------------------------------------------------------

    func testImportConfigValidatesSavesAndAppliesImmediately() throws {
        let machine = Machine()
        let file = makeTempDir() + "/edited.json"
        writeText(file, #"{"blocklist": ["new.com"], "schedule": {"days": [0,1,2,3,4,5,6]}}"#)
        XCTAssertEqual(machine.importConfig(file, now: workTime), 0)
        XCTAssertEqual(try Config.load(path: machine.paths.configFile).blocklist, ["new.com"])
        XCTAssertEqual(mode(machine.paths.configFile), 0o644)
        XCTAssertTrue(try HostsFile(path: machine.paths.hostsFile).matches(["new.com", "www.new.com"]))
    }

    func testAFreshInstallIsBlockingEvenOutsideWorkHours() {
        let machine = Machine()
        XCTAssertEqual(machine.run("tick", now: idleTime), 0)
        XCTAssertTrue(machine.isBlocked)
    }

    func testImportConfigRejectsAnInvalidFileAndKeepsTheOldConfig() throws {
        let machine = Machine()
        XCTAssertEqual(machine.run("tick", now: idleTime), 0)  // creates the folders
        try Config(blocklist: ["old.com"]).save(path: machine.paths.configFile)
        XCTAssertEqual(machine.run("tick", now: idleTime), 0)  // old.com is scheduled-only: open
        let file = makeTempDir() + "/edited.json"
        for bad in [#"{"blocklist": ["x.com\n1.2.3.4 apple.com"]}"#, "{broken", #"{"schedule": {"work_start": "25:00"}}"#] {
            writeText(file, bad)
            XCTAssertEqual(machine.importConfig(file, now: workTime), 1)
            XCTAssertEqual(try Config.load(path: machine.paths.configFile).blocklist, ["old.com"])
        }
        XCTAssertFalse(machine.isBlocked)
    }

    func testImportConfigRefusesASymlinkedFile() throws {
        let machine = Machine()
        let dir = makeTempDir()
        writeText(dir + "/real.json", #"{"blocklist": ["x.com"]}"#)
        try FileManager.default.createSymbolicLink(atPath: dir + "/link.json", withDestinationPath: dir + "/real.json")
        XCTAssertEqual(machine.run("import-config", dir + "/link.json", "--sha256", sha256(ofFile: dir + "/real.json"),
                                   now: workTime), 1)
        XCTAssertTrue(machine.err[0].contains("symlink"))
        XCTAssertFalse(exists(machine.paths.configFile))
    }

    func testImportConfigRefusesAMissingFile() {
        let machine = Machine()
        XCTAssertEqual(machine.importConfig("/nonexistent/config.json", now: workTime), 1)
        XCTAssertFalse(exists(machine.paths.configFile))
    }

    func testImportConfigRefusesAFileThatChangedAfterItWasApproved() throws {
        // Between the challenge and root reading the draft, another program
        // running as the user swaps in its own settings.
        let machine = Machine()
        let file = makeTempDir() + "/draft.json"
        writeText(file, #"{"blocklist": ["approved.com"]}"#)
        let approved = sha256(ofFile: file)
        writeText(file, #"{"blocklist": ["swapped.com"], "reflection": {"enabled": false}}"#)

        XCTAssertEqual(machine.run("import-config", file, "--sha256", approved, now: workTime), 1)
        XCTAssertEqual(machine.err, ["focus: error: the settings file changed after it was approved; nothing was saved"])
        XCTAssertFalse(exists(machine.paths.configFile))
        XCTAssertFalse(machine.isBlocked)
    }

    func testImportConfigReadsAtMostAMillionBytes() throws {
        let machine = Machine()
        let file = makeTempDir() + "/big.json"
        let json = #"{"blocklist": ["new.com"]}"#
        writeText(file, json + String(repeating: " ", count: 1_000_000 - json.utf8.count))
        XCTAssertEqual(machine.importConfig(file, now: workTime), 0)

        writeText(file, json + String(repeating: " ", count: 1_000_001 - json.utf8.count))
        XCTAssertEqual(machine.importConfig(file, now: workTime), 1)
        XCTAssertEqual(machine.err, ["focus: error: file too large: \(file)"])
    }

    // ---- one command at a time ---------------------------------------------------------------

    func testAMutatingCommandWaitsForTheLock() throws {
        // The once-a-minute tick and a menu command both load, change and
        // save state.json; whichever comes second must wait for the first.
        let machine = Machine()
        try FileSafety.ensureDirs(machine.paths, trust: testTrust)
        let held = try FileLock(path: machine.paths.lockFile, trust: testTrust)

        let finished = expectation(description: "the command ran")
        var status: Int32 = -1
        DispatchQueue.global().async {
            status = machine.run("on", now: self.idleTime)
            finished.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(exists(machine.paths.stateFile), "must not have run while the lock was held")

        held.unlock()
        wait(for: [finished], timeout: 10)
        XCTAssertEqual(status, 0)
        XCTAssertEqual(machine.state.mode, .on)
    }

    func testReadOnlyCommandsNeverCreateTheLockFile() {
        let machine = Machine()
        XCTAssertEqual(machine.run("status", root: false, now: workTime), 0)
        XCTAssertEqual(machine.run("--version", root: false, now: workTime), 0)
        XCTAssertFalse(exists(machine.paths.lockFile))
    }

    // ---- tick ------------------------------------------------------------------------------

    func testTickSkipsAMalformedConfigWithoutFailingOrTouchingHosts() {
        let machine = Machine()
        XCTAssertEqual(machine.run("tick", now: workTime), 0)
        let blocked = readText(machine.paths.hostsFile)
        writeText(machine.paths.configFile, #"{"blocklist": ["evil.com 0.0.0.0 bank.com"]}"#)
        machine.fake.logs = []

        XCTAssertEqual(machine.run("tick", now: idleTime), 0)
        XCTAssertEqual(readText(machine.paths.hostsFile), blocked)
        XCTAssertEqual(machine.fake.logs.count, 1)
        XCTAssertTrue(machine.fake.logs[0].hasPrefix("skipping tick — invalid config: "))
    }

    func testTickReportsUntrustedDirectoriesAndLeavesHostsUntouched() {
        let machine = Machine()
        machine.fake.trust = .root
        XCTAssertEqual(machine.run("tick", now: workTime), 1)
        XCTAssertTrue(machine.err[0].hasPrefix("focus: error: "))
        XCTAssertEqual(readText(machine.paths.hostsFile), "127.0.0.1 localhost\n")
    }

    // ---- install / uninstall ------------------------------------------------------------------

    func testInstallThenUninstallPurge() {
        let machine = Machine()
        XCTAssertEqual(machine.run("install", now: workTime), 0)
        XCTAssertEqual(Service.installedHelperPath(plist: machine.paths.plistFile, trust: testTrust),
                       machine.paths.helperFile)
        XCTAssertEqual(machine.run("tick", now: workTime), 0)
        XCTAssertTrue(machine.isBlocked)

        XCTAssertEqual(machine.run("uninstall", now: workTime), 0)
        XCTAssertFalse(machine.isBlocked)
        XCTAssertFalse(exists(machine.paths.plistFile))
        XCTAssertTrue(exists(machine.paths.configFile))

        XCTAssertEqual(machine.run("uninstall", "--purge", now: workTime), 0)
        XCTAssertFalse(exists(machine.paths.baseDir))
        XCTAssertEqual(machine.err, [])
    }
}
