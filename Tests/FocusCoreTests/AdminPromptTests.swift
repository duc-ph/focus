import XCTest
@testable import FocusCore

final class AdminPromptTests: XCTestCase {
    private let installed = "/Library/focus/bin/focus-helper"
    private let bundled = "/Applications/Focus.app/Contents/MacOS/focus-helper"
    private let digest = String(repeating: "0123456789abcdef", count: 4)

    private func line(_ action: RootAction, installed: String? = "/Library/focus/bin/focus-helper",
                      bundled: String = "/Applications/Focus.app/Contents/MacOS/focus-helper") -> [String]? {
        AdminPrompt.commandLine(action, installedHelper: installed, bundledHelper: bundled)
    }

    // ---- what may run as root ---------------------------------------------------

    func testEverydayActionsRunTheInstalledHelper() {
        XCTAssertEqual(line(.on), [installed, "on"])
        XCTAssertEqual(line(.off(duration: nil)), [installed, "off"])
        XCTAssertEqual(line(.off(duration: "30m")), [installed, "off", "--for", "30m"])
        XCTAssertEqual(line(.auto), [installed, "auto"])
        XCTAssertEqual(line(.importConfig(file: "/tmp/draft.json", sha256: digest)),
                       [installed, "import-config", "/tmp/draft.json", "--sha256", digest])
        XCTAssertEqual(line(.uninstall), [installed, "uninstall", "--purge"])
    }

    func testEverydayActionsAreRefusedWithoutATrustedInstalledHelper() {
        // Never fall back to the helper inside the app bundle for these.
        for action in [RootAction.on, .off(duration: nil), .off(duration: "5m"), .auto,
                       .importConfig(file: "/tmp/draft.json", sha256: digest), .uninstall] {
            XCTAssertNil(line(action, installed: nil), "\(action)")
        }
    }

    func testInstallRunsTheBundledHelperWithOnlyTheWordInstall() {
        XCTAssertEqual(line(.install), [bundled, "install"])
        XCTAssertEqual(line(.install, installed: nil), [bundled, "install"])
    }

    func testInstallIsRefusedUnlessTheAppIsInApplications() {
        for path in ["/Volumes/Focus/Focus.app/Contents/MacOS/focus-helper",
                     "/private/var/folders/x/T/AppTranslocation/1/d/Focus.app/Contents/MacOS/focus-helper",
                     "/Users/sam/Downloads/Focus.app/Contents/MacOS/focus-helper"] {
            XCTAssertNil(line(.install, bundled: path), path)
        }
    }

    func testEveryRootActionIsACommandTheHelperUnderstandsAndGates() throws {
        // What the app writes and what the helper reads must not drift apart.
        let expected: [(RootAction, HelperCommand)] = [
            (.on, .on(duration: nil)),
            (.off(duration: nil), .off(duration: nil)),
            (.off(duration: "30m"), .off(duration: "30m")),
            (.auto, .auto),
            (.importConfig(file: "/tmp/draft.json", sha256: digest),
             .importConfig(file: "/tmp/draft.json", sha256: digest)),
            (.uninstall, .uninstall(purge: true)),
            (.install, .install),
        ]
        for (action, command) in expected {
            let arguments = Array(try XCTUnwrap(line(action), "\(action)").dropFirst())
            let parsed = try HelperCommand.parse(arguments)
            XCTAssertEqual(parsed, command, "\(action)")
            XCTAssertTrue(parsed.requiresRoot, "\(action)")
        }
        for choice in BreakSettings.menuChoices {
            let arguments = Array(try XCTUnwrap(line(.off(duration: choice))).dropFirst())
            XCTAssertEqual(try HelperCommand.parse(arguments), .off(duration: choice))
        }
    }

    // ---- the AppleScript handed to osascript --------------------------------------

    func testScriptQuotesEveryArgument() {
        XCTAssertEqual(
            AdminPrompt.appleScript(commandLine: [installed, "off", "--for", "30m"]),
            "do shell script \"'/Library/focus/bin/focus-helper' 'off' '--for' '30m'\" with administrator privileges")
    }

    func testScriptEscapesQuotesAndBackslashes() {
        // Argument:  a'b"c\d $(x)
        XCTAssertEqual(
            AdminPrompt.appleScript(commandLine: ["/bin/x", "a'b\"c\\d $(x)"]),
            "do shell script \"'/bin/x' 'a'\\\\''b\\\"c\\\\d $(x)'\" with administrator privileges")
    }

    func testScriptSurvivesARealShell() throws {
        // Same quoting, minus the privileges: the shell must hand back the
        // awkward argument unchanged. Runs osascript without any prompt.
        let awkward = "a'b\"c\\d $(echo x) `id`; rm -rf"
        let script = AdminPrompt.appleScript(commandLine: ["/usr/bin/printf", "%s", awkward])
            .replacingOccurrences(of: " with administrator privileges", with: "")
        let result = Subprocess.run("/usr/bin/osascript", ["-e", script],
                                    environment: AdminPrompt.environment(from: ProcessInfo.processInfo.environment))
        XCTAssertEqual(result.status, 0, result.errorOutput)
        XCTAssertEqual(result.output, awkward + "\n")
    }

    // ---- what osascript is started with ----------------------------------------------

    func testOsascriptGetsOnlyASmallFixedEnvironment() {
        let inherited = [
            "PATH": "/tmp/evil:/usr/bin", "HOME": "/Users/sam", "USER": "sam", "LOGNAME": "sam",
            "TMPDIR": "/var/folders/x/T/", "__CF_USER_TEXT_ENCODING": "0x1F5:0x0:0x0",
            "DYLD_INSERT_LIBRARIES": "/tmp/evil.dylib", "OSA_LIBRARY_PATH": "/tmp", "LANG": "en_US.UTF-8",
        ]
        XCTAssertEqual(AdminPrompt.environment(from: inherited), [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/Users/sam", "USER": "sam", "LOGNAME": "sam",
            "TMPDIR": "/var/folders/x/T/", "__CF_USER_TEXT_ENCODING": "0x1F5:0x0:0x0",
        ])
        XCTAssertEqual(AdminPrompt.environment(from: ["SHELL": "/bin/zsh"]),
                       ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
    }

    // ---- running an action: find the helper, launch osascript, read the result ----------

    /// Stands in for starting osascript; records what it was asked to run.
    private final class FakeLauncher {
        var calls: [(program: String, arguments: [String], environment: [String: String])] = []
        var result = Subprocess.Result(status: 0, output: "", errorOutput: "")

        func run(_ action: RootAction, plist: String, bundled: String) -> AdminPrompt.Outcome {
            AdminPrompt.run(action, bundledHelper: bundled, plist: plist, trust: testTrust,
                            environment: ["HOME": "/Users/sam", "SECRET": "x"]) { program, arguments, environment in
                self.calls.append((program, arguments, environment))
                return self.result
            }
        }
    }

    func testRunRefusesEverydayActionsWhenNothingTrustedIsInstalled() throws {
        let launcher = FakeLauncher()
        let nowhere = testPaths(makeTempDir()).plistFile
        for action in [RootAction.on, .off(duration: "5m"), .auto, .uninstall,
                       .importConfig(file: "/tmp/draft.json", sha256: digest)] {
            XCTAssertEqual(launcher.run(action, plist: nowhere, bundled: bundled),
                           .failed("Focus is not set up yet. Choose \"Finish setup…\" from the Focus menu first."))
        }
        // Installed, then made writable by others: looked up fresh, so refused.
        let paths = try makeInstalledFocus()
        XCTAssertEqual(chmod(paths.helperFile, 0o777), 0)
        XCTAssertEqual(launcher.run(.on, plist: paths.plistFile, bundled: bundled),
                       .failed("Focus is not set up yet. Choose \"Finish setup…\" from the Focus menu first."))
        XCTAssertTrue(launcher.calls.isEmpty, "nothing may be started")
    }

    func testRunRefusesToInstallFromOutsideApplications() {
        let launcher = FakeLauncher()
        let outcome = launcher.run(.install, plist: testPaths(makeTempDir()).plistFile,
                                   bundled: "/Volumes/Focus/Focus.app/Contents/MacOS/focus-helper")
        XCTAssertEqual(outcome, .failed("Move Focus to your Applications folder first, then open it from there."))
        XCTAssertTrue(launcher.calls.isEmpty)
    }

    func testRunStartsOsascriptWithTheInstalledHelperAndTheSmallEnvironment() throws {
        let paths = try makeInstalledFocus()
        let launcher = FakeLauncher()
        XCTAssertEqual(launcher.run(.off(duration: "5m"), plist: paths.plistFile, bundled: bundled), .done)
        XCTAssertEqual(launcher.calls.count, 1)
        XCTAssertEqual(launcher.calls[0].program, "/usr/bin/osascript")
        XCTAssertEqual(launcher.calls[0].arguments, [
            "-e", "do shell script \"'\(paths.helperFile)' 'off' '--for' '5m'\" with administrator privileges",
        ])
        XCTAssertEqual(launcher.calls[0].environment,
                       ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/Users/sam"])
    }

    func testRunInstallsFromTheBundledHelperEvenWhenNothingIsInstalled() {
        let launcher = FakeLauncher()
        XCTAssertEqual(launcher.run(.install, plist: testPaths(makeTempDir()).plistFile, bundled: bundled), .done)
        XCTAssertEqual(launcher.calls.map(\.arguments), [[
            "-e", "do shell script \"'\(bundled)' 'install'\" with administrator privileges",
        ]])
    }

    func testRunReportsWhatOsascriptSaid() throws {
        let paths = try makeInstalledFocus()
        let launcher = FakeLauncher()
        func outcome(_ status: Int32, _ errorOutput: String) -> AdminPrompt.Outcome {
            launcher.result = Subprocess.Result(status: status, output: "", errorOutput: errorOutput)
            return launcher.run(.on, plist: paths.plistFile, bundled: bundled)
        }
        XCTAssertEqual(outcome(1, "0:86: execution error: User canceled. (-128)\n"), .cancelled)
        XCTAssertEqual(outcome(1, "0:99: execution error: focus: error: boom (1)\n"), .failed("boom"))
        XCTAssertEqual(outcome(-1, ""), .failed("The action did not complete."))  // osascript did not start
    }

    // ---- reading the result -------------------------------------------------------

    func testOutcomes() {
        XCTAssertEqual(AdminPrompt.outcome(exitStatus: 0, errorOutput: ""), .done)
        XCTAssertEqual(
            AdminPrompt.outcome(exitStatus: 1, errorOutput: "0:86: execution error: User canceled. (-128)\n"),
            .cancelled)
        XCTAssertEqual(
            AdminPrompt.outcome(exitStatus: 1, errorOutput:
                "0:99: execution error: focus: error: invalid blocklist entry \"a b\": expected a bare hostname\nmore (1)\n"),
            .failed("invalid blocklist entry \"a b\": expected a bare hostname"))
        XCTAssertEqual(AdminPrompt.outcome(exitStatus: 1, errorOutput: "something else"),
                       .failed("The action did not complete."))
    }

    func testOutcomeDropsTheExitStatusOsascriptAppends() {
        func failure(_ line: String) -> AdminPrompt.Outcome {
            AdminPrompt.outcome(exitStatus: 1, errorOutput: "0:99: execution error: focus: error: \(line)\n")
        }
        XCTAssertEqual(failure("file too large: /tmp/x.json (1)"), .failed("file too large: /tmp/x.json"))
        XCTAssertEqual(failure("launchctl could not load the daemon (exit status 5) (1)"),
                       .failed("launchctl could not load the daemon (exit status 5)"))
        // Only a trailing " (number)" is osascript's; anything else is the message.
        XCTAssertEqual(failure("path not owned by root: /x (uid 501)"),
                       .failed("path not owned by root: /x (uid 501)"))
        XCTAssertEqual(failure("cannot open /tmp/a (1).json: No such file"),
                       .failed("cannot open /tmp/a (1).json: No such file"))
        XCTAssertEqual(failure("(1)"), .failed("(1)"))
    }
}

final class SetupTests: XCTestCase {
    private func makeInstalled() throws -> Paths { try makeInstalledFocus() }

    func testParseVersion() {
        XCTAssertEqual(Setup.parseVersion("focus 2.0.0\n"), "2.0.0")
        XCTAssertEqual(Setup.parseVersion("focus 2.1.0"), "2.1.0")
        XCTAssertNil(Setup.parseVersion(""))
        XCTAssertNil(Setup.parseVersion("usage: focus-helper <command>"))
        XCTAssertNil(Setup.parseVersion("focus "))
    }

    func testNotInstalledWhenThereIsNoTrustedHelper() throws {
        let paths = testPaths(makeTempDir())
        XCTAssertEqual(Setup.state(plist: paths.plistFile, trust: testTrust, appVersion: "2.0.0") { _ in
            XCTFail("must not run anything"); return nil
        }, .notInstalled)

        // Installed, but owned by an ordinary user: not trusted, so not installed.
        let installed = try makeInstalled()
        XCTAssertEqual(Setup.state(plist: installed.plistFile, trust: .root, appVersion: "2.0.0") { _ in
            XCTFail("must not run an untrusted helper"); return nil
        }, .notInstalled)
    }

    func testOlderDaemonWhenOnlyTheOldPythonDaemonIsThere() throws {
        let paths = try makeInstalled()
        let body: NSDictionary = [
            "Label": Paths.launchdLabel,
            "ProgramArguments": ["/usr/bin/python3", "-I", "/Library/focus/lib/focus_daemon.py", "tick"],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: body, format: .xml, options: 0)
        try FileSafety.atomicWrite(paths.plistFile, data, mode: 0o644)
        // Sites are being blocked by that daemon, but there is no helper this app may run.
        XCTAssertEqual(Setup.state(plist: paths.plistFile, trust: testTrust, appVersion: "2.0.0") { _ in
            XCTFail("must not run anything"); return nil
        }, .olderDaemon)
        // The same plist owned by someone root does not trust counts for nothing.
        XCTAssertEqual(Setup.state(plist: paths.plistFile, trust: .root, appVersion: "2.0.0") { _ in nil },
                       .notInstalled)
    }

    func testAPlistForSomethingElseIsNotAnOlderFocus() throws {
        let paths = try makeInstalled()
        let body: NSDictionary = ["Label": "com.example.other", "ProgramArguments": ["/bin/true"]]
        let data = try PropertyListSerialization.data(fromPropertyList: body, format: .xml, options: 0)
        try FileSafety.atomicWrite(paths.plistFile, data, mode: 0o644)
        XCTAssertEqual(Setup.state(plist: paths.plistFile, trust: testTrust, appVersion: "2.0.0") { _ in nil },
                       .notInstalled)
    }

    func testOnlyAUsableHelperCountsAsInstalled() {
        XCTAssertFalse(SetupState.notInstalled.isInstalled)
        XCTAssertFalse(SetupState.olderDaemon.isInstalled)
        XCTAssertTrue(SetupState.needsUpdate(helper: "/h").isInstalled)
        XCTAssertTrue(SetupState.ready(helper: "/h").isInstalled)
    }

    func testReadyWhenTheInstalledHelperHasTheAppsVersion() throws {
        let paths = try makeInstalled()
        var asked: [String] = []
        let state = Setup.state(plist: paths.plistFile, trust: testTrust, appVersion: "2.0.0") { helper in
            asked.append(helper)
            return "focus 2.0.0\n"
        }
        XCTAssertEqual(state, .ready(helper: paths.helperFile))
        XCTAssertEqual(asked, [paths.helperFile])
    }

    func testNeedsUpdateWhenVersionsDifferOrCannotBeRead() throws {
        let paths = try makeInstalled()
        for output in ["focus 1.9.0\n", "focus 2.0.1\n", "garbage", nil] {
            XCTAssertEqual(
                Setup.state(plist: paths.plistFile, trust: testTrust, appVersion: "2.0.0") { _ in output },
                .needsUpdate(helper: paths.helperFile), "\(output ?? "nil")")
        }
    }

    // ---- remembering the helper's version ------------------------------------------------

    func testVersionOutputIsRememberedUntilTheHelperFileChanges() throws {
        let helper = makeTempDir() + "/focus-helper"
        writeText(helper, "v1")
        var runs = 0
        let cache = VersionCache { _ in runs += 1; return "focus 2.0.0\n" }
        XCTAssertEqual(cache.output(for: helper), "focus 2.0.0\n")
        XCTAssertEqual(cache.output(for: helper), "focus 2.0.0\n")
        XCTAssertEqual(runs, 1, "the helper must not be started again for an unchanged file")

        // An update replaces the file: new modification time, so ask again.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)],
                                              ofItemAtPath: helper)
        XCTAssertEqual(cache.output(for: helper), "focus 2.0.0\n")
        XCTAssertEqual(runs, 2)

        // A different helper path is a different question.
        let other = makeTempDir() + "/focus-helper"
        writeText(other, "v1")
        _ = cache.output(for: other)
        XCTAssertEqual(runs, 3)
    }

    func testAFailedVersionCheckIsNotRemembered() {
        let helper = makeTempDir() + "/focus-helper"
        writeText(helper, "v1")
        var answers: [String?] = [nil, "focus 2.0.0\n"]
        let cache = VersionCache { _ in answers.removeFirst() }
        XCTAssertNil(cache.output(for: helper))
        XCTAssertEqual(cache.output(for: helper), "focus 2.0.0\n")
    }

    func testAMissingHelperIsNeverRun() {
        let cache = VersionCache { _ in XCTFail("must not run"); return "x" }
        XCTAssertNil(cache.output(for: makeTempDir() + "/gone"))
    }
}
