import XCTest
@testable import FocusCore

final class SystemTests: XCTestCase {
    func testRunningExecutablePathIsTheRealProgramFile() {
        // Under `swift test` the running program is Xcode's `xctest` tool.
        let path = runningExecutablePath()
        XCTAssertTrue(path.hasPrefix("/"), path)
        XCTAssertEqual((path as NSString).lastPathComponent, "xctest")
        var info = stat()
        XCTAssertEqual(lstat(path, &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFREG, "must be the file itself, not a symlink")
    }

    // ---- starting other programs -------------------------------------------------------

    func testSubprocessPassesExactlyTheGivenEnvironment() {
        XCTAssertEqual(Subprocess.run("/usr/bin/env", [], environment: [:]),
                       Subprocess.Result(status: 0, output: "", errorOutput: ""))
        XCTAssertEqual(Subprocess.run("/usr/bin/env", [], environment: ["FOCUS_TEST": "1"]).output,
                       "FOCUS_TEST=1\n")
    }

    func testSubprocessReportsExitStatusOutputAndErrors() {
        XCTAssertEqual(Subprocess.run("/usr/bin/false", [], environment: [:]).status, 1)
        XCTAssertEqual(Subprocess.run("/bin/echo", ["a b", "c"], environment: [:]).output, "a b c\n")
        let failed = Subprocess.run("/bin/ls", ["/nonexistent-focus-test"], environment: [:])
        XCTAssertNotEqual(failed.status, 0)
        XCTAssertTrue(failed.errorOutput.contains("/nonexistent-focus-test"), failed.errorOutput)
    }

    func testSubprocessThatCannotStartGivesMinusOne() {
        XCTAssertEqual(Subprocess.run("/nonexistent/program", ["x"], environment: [:]),
                       Subprocess.Result(status: -1, output: "", errorOutput: ""))
    }

    func testSubprocessCopesWithMoreOutputThanAPipeHolds() {
        // 200 KB on stderr while nothing reads stdout must not stall.
        let result = Subprocess.run("/bin/sh", ["-c", "head -c 200000 /dev/zero | tr '\\0' 'e' >&2; echo done"],
                                    environment: [:])
        XCTAssertEqual(result.output, "done\n")
        XCTAssertEqual(result.errorOutput.count, 200_000)
    }

    // ---- the root log -------------------------------------------------------------------

    func testLogAppendAddsToAPlainFile() {
        let log = makeTempDir() + "/focus.log"
        System.appendToFile(log, "one\n")
        System.appendToFile(log, "two\n")
        XCTAssertEqual(readText(log), "one\ntwo\n")
        XCTAssertEqual(mode(log), 0o644)
    }

    func testLogAppendRefusesASymlink() throws {
        // Root must not be steered into appending to a file of someone's choosing.
        let dir = makeTempDir()
        writeText(dir + "/victim", "untouched\n")
        try FileManager.default.createSymbolicLink(atPath: dir + "/focus.log", withDestinationPath: dir + "/victim")
        System.appendToFile(dir + "/focus.log", "line\n")
        XCTAssertEqual(readText(dir + "/victim"), "untouched\n")
    }
}
