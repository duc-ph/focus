import XCTest
@testable import FocusCore

final class LoginAgentTests: XCTestCase {
    private let appExecutable = "/Applications/Focus.app/Contents/MacOS/Focus"

    private func parse(_ text: String) throws -> NSDictionary {
        try PropertyListSerialization.propertyList(from: Data(text.utf8), format: nil) as! NSDictionary
    }

    private func makeAgentPath() -> String {
        makeTempDir() + "/LaunchAgents/com.ducpham.focus.menubar.plist"
    }

    func testPlistPathIsInTheUsersLaunchAgents() {
        XCTAssertEqual(LoginAgent.plistPath(home: "/Users/sam"),
                       "/Users/sam/Library/LaunchAgents/com.ducpham.focus.menubar.plist")
    }

    func testPlistStartsTheAppAtLogin() throws {
        let expected: NSDictionary = [
            "Label": "com.ducpham.focus.menubar",
            "ProgramArguments": [appExecutable],
            "RunAtLoad": true,
        ]
        XCTAssertEqual(try parse(LoginAgent.renderPlist(executable: appExecutable)), expected)
    }

    func testPlistEscapesXMLCharacters() throws {
        let odd = "/Applications/A&B <x>.app/Contents/MacOS/Focus"
        let plist = try parse(LoginAgent.renderPlist(executable: odd))
        XCTAssertEqual(plist["ProgramArguments"] as? [String], [odd])
    }

    func testStaleWhenMissingUnreadableOrPointingElsewhere() {
        XCTAssertTrue(LoginAgent.isStale(existing: nil, executable: appExecutable))
        XCTAssertTrue(LoginAgent.isStale(existing: Data("junk".utf8), executable: appExecutable))
        let other = Data(LoginAgent.renderPlist(executable: "/Applications/Old/Focus.app/Contents/MacOS/Focus").utf8)
        XCTAssertTrue(LoginAgent.isStale(existing: other, executable: appExecutable))
    }

    func testNotStaleWhenItPointsAtTheExecutable() {
        let current = Data(LoginAgent.renderPlist(executable: appExecutable).utf8)
        XCTAssertFalse(LoginAgent.isStale(existing: current, executable: appExecutable))
        // The plist the old build script wrote (one-line layout, same meaning).
        let old = """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict>
            <key>Label</key><string>com.ducpham.focus.menubar</string>
            <key>ProgramArguments</key><array><string>\(appExecutable)</string></array>
            <key>RunAtLoad</key><true/>
            </dict></plist>
            """
        XCTAssertFalse(LoginAgent.isStale(existing: Data(old.utf8), executable: appExecutable))
    }

    func testEnsureWritesAMissingPlistAndCreatesTheFolder() throws {
        let path = makeAgentPath()
        XCTAssertTrue(try LoginAgent.ensure(plistPath: path, executable: appExecutable))
        XCTAssertEqual(readText(path), LoginAgent.renderPlist(executable: appExecutable))
        XCTAssertEqual(mode(path), 0o644)
    }

    func testEnsureLeavesAnUpToDatePlistAlone() throws {
        let path = makeAgentPath()
        _ = try LoginAgent.ensure(plistPath: path, executable: appExecutable)
        XCTAssertFalse(try LoginAgent.ensure(plistPath: path, executable: appExecutable))
    }

    func testEnsureRewritesAStalePlist() throws {
        let path = makeAgentPath()
        _ = try LoginAgent.ensure(plistPath: path, executable: "/Applications/Old.app/Contents/MacOS/Focus")
        XCTAssertTrue(try LoginAgent.ensure(plistPath: path, executable: appExecutable))
        XCTAssertEqual(readText(path), LoginAgent.renderPlist(executable: appExecutable))
    }

    func testEnsureNeverWritesWhenNotRunningFromApplications() throws {
        for executable in ["/Volumes/Focus/Focus.app/Contents/MacOS/Focus",
                           "/private/var/folders/ab/T/AppTranslocation/1234/d/Focus.app/Contents/MacOS/Focus",
                           "/Users/sam/Applications/Focus.app/Contents/MacOS/Focus",
                           "/Users/sam/Downloads/Focus.app/Contents/MacOS/Focus"] {
            let path = makeAgentPath()
            XCTAssertFalse(try LoginAgent.ensure(plistPath: path, executable: executable), executable)
            XCTAssertFalse(exists(path), executable)
        }
    }

    func testRemoveDeletesThePlistAndIsHarmlessWhenAbsent() throws {
        let path = makeAgentPath()
        _ = try LoginAgent.ensure(plistPath: path, executable: appExecutable)
        LoginAgent.remove(plistPath: path)
        XCTAssertFalse(exists(path))
        LoginAgent.remove(plistPath: path)
    }
}
