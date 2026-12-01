import XCTest
@testable import FocusCore

final class FileSafetyTests: XCTestCase {
    func testProductionPaths() {
        let p = Paths.production
        XCTAssertEqual(p.baseDir, "/Library/focus")
        XCTAssertEqual(p.configFile, "/Library/focus/etc/config.json")
        XCTAssertEqual(p.stateFile, "/Library/focus/var/state.json")
        XCTAssertEqual(p.lockFile, "/Library/focus/var/focus.lock")
        XCTAssertEqual(p.logDir, "/Library/focus/var")
        XCTAssertEqual(p.logFile, "/Library/focus/var/focus.log")
        XCTAssertEqual(p.daemonOutLog, "/Library/focus/var/daemon.out.log")
        XCTAssertEqual(p.daemonErrLog, "/Library/focus/var/daemon.err.log")
        XCTAssertEqual(p.hostsFile, "/etc/hosts")
        XCTAssertEqual(p.helperFile, "/Library/focus/bin/focus-helper")
        XCTAssertEqual(p.legacyLibDir, "/Library/focus/lib")
        XCTAssertEqual(p.plistFile, "/Library/LaunchDaemons/com.ducpham.focus.daemon.plist")
    }

    func testAtomicWriteReplacesFileWithRequestedMode() throws {
        let dir = makeTempDir()
        let path = dir + "/file.txt"
        writeText(path, "old")
        try FileSafety.atomicWrite(path, Data("new\n".utf8), mode: 0o644)
        XCTAssertEqual(readText(path), "new\n")
        XCTAssertEqual(mode(path), 0o644)
        // No temp file left behind.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir), ["file.txt"])
    }

    func testAtomicWriteReplacesSymlinkInsteadOfWritingThroughIt() throws {
        let dir = makeTempDir()
        writeText(dir + "/victim", "untouched")
        try FileManager.default.createSymbolicLink(atPath: dir + "/link", withDestinationPath: dir + "/victim")
        try FileSafety.atomicWrite(dir + "/link", Data("new".utf8), mode: 0o644)
        XCTAssertEqual(readText(dir + "/victim"), "untouched")
        XCTAssertEqual(readText(dir + "/link"), "new")
    }

    func testCheckSecureRejectsPathNotOwnedByRoot() {
        // The temp dir belongs to the test user, so strict root trust rejects it.
        let target = makeTempDir() + "/focus/config.json"
        XCTAssertThrowsError(try FileSafety.checkSecure(target, trust: .root)) { error in
            guard case FocusError.insecurePath = error else { return XCTFail("\(error)") }
        }
    }

    func testCheckSecureAcceptsTrustedOwner() throws {
        let dir = makeTempDir()
        try FileSafety.checkSecure(dir + "/focus/config.json", trust: testTrust)
        try FileSafety.checkSecure(dir, trust: testTrust)
    }

    func testCheckSecureRejectsSymlinkedComponent() throws {
        let dir = makeTempDir()
        try FileManager.default.createDirectory(atPath: dir + "/real", withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(atPath: dir + "/link", withDestinationPath: dir + "/real")
        XCTAssertThrowsError(try FileSafety.checkSecure(dir + "/link", trust: testTrust))
        XCTAssertThrowsError(try FileSafety.checkSecure(dir + "/link/config.json", trust: testTrust))
    }

    func testCheckSecureRejectsGroupOrOtherWritableComponent() throws {
        let dir = makeTempDir()
        for bits in [0o775, 0o757] {
            let sub = dir + "/sub\(bits)"
            try FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: false)
            chmod(sub, mode_t(bits))
            XCTAssertThrowsError(try FileSafety.checkSecure(sub + "/config.json", trust: testTrust))
        }
    }

    func testCheckSecureRejectsRelativeAndDotDotPaths() {
        XCTAssertThrowsError(try FileSafety.checkSecure("relative/path", trust: testTrust))
        XCTAssertThrowsError(try FileSafety.checkSecure(makeTempDir() + "/a/../b", trust: testTrust))
    }

    func testEnsureDirsCreatesTree0755EvenWithLooseUmask() throws {
        let paths = testPaths(makeTempDir())
        let old = umask(0)
        defer { umask(old) }
        try FileSafety.ensureDirs(paths, trust: testTrust)
        for dir in [paths.baseDir, paths.baseDir + "/etc", paths.baseDir + "/var", paths.baseDir + "/bin"] {
            XCTAssertEqual(mode(dir), 0o755, dir)
        }
        try FileSafety.ensureDirs(paths, trust: testTrust)  // idempotent
    }

    func testEnsureDirsRefusesUntrustedLocation() {
        let paths = testPaths(makeTempDir())
        XCTAssertThrowsError(try FileSafety.ensureDirs(paths, trust: .root))
        XCTAssertFalse(exists(paths.baseDir))
    }

    func testEnsureDirsRefusesSymlinkedBaseDir() throws {
        let dir = makeTempDir()
        let paths = testPaths(dir)
        try FileManager.default.createDirectory(atPath: dir + "/elsewhere", withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(atPath: paths.baseDir, withDestinationPath: dir + "/elsewhere")
        XCTAssertThrowsError(try FileSafety.ensureDirs(paths, trust: testTrust))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir + "/elsewhere"), [])
    }

    // ---- the lock that keeps two helper commands apart ---------------------------

    func testLockCreatesAPlainFileAndCanBeTakenAgainOnceReleased() throws {
        let path = makeTempDir() + "/focus.lock"
        let first = try FileLock(path: path, trust: testTrust)
        XCTAssertEqual(mode(path), 0o644)
        first.unlock()
        first.unlock()  // harmless
        try FileLock(path: path, trust: testTrust).unlock()
    }

    func testASecondLockWaitsForTheFirst() throws {
        let path = makeTempDir() + "/focus.lock"
        let first = try FileLock(path: path, trust: testTrust)
        let acquired = expectation(description: "second lock acquired")
        let gotIt = NSLock()
        var hasSecond = false
        DispatchQueue.global().async {
            let second = try? FileLock(path: path, trust: testTrust)
            gotIt.lock(); hasSecond = second != nil; gotIt.unlock()
            second?.unlock()
            acquired.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.3)
        gotIt.lock(); XCTAssertFalse(hasSecond, "must still be waiting"); gotIt.unlock()
        first.unlock()
        wait(for: [acquired], timeout: 10)
        XCTAssertTrue(hasSecond)
    }

    func testLockIsRefusedIfTheFileWasRemovedWhileWaiting() throws {
        // Uninstall deletes the lock file while holding the lock. A command
        // that was waiting must not carry on as if nothing had happened.
        let path = makeTempDir() + "/focus.lock"
        let fd = try FileLock.openFile(path)
        defer { close(fd) }
        unlink(path)
        XCTAssertThrowsError(try FileLock.waitForLock(fd, path: path)) { error in
            guard case FocusError.io = error else { return XCTFail("\(error)") }
        }
    }

    func testLockRefusesASymlinkAndAnUntrustedFolder() throws {
        let dir = makeTempDir()
        writeText(dir + "/elsewhere", "")
        try FileManager.default.createSymbolicLink(atPath: dir + "/focus.lock", withDestinationPath: dir + "/elsewhere")
        XCTAssertThrowsError(try FileLock(path: dir + "/focus.lock", trust: testTrust))
        XCTAssertThrowsError(try FileLock(path: dir + "/other.lock", trust: .root)) { error in
            guard case FocusError.insecurePath = error else { return XCTFail("\(error)") }
        }
        XCTAssertFalse(exists(dir + "/other.lock"))
    }
}
