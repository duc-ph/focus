import XCTest
@testable import FocusCore

final class HostsFileTests: XCTestCase {
    private let start = "# === FOCUS BLOCKER START ==="
    private let end = "# === FOCUS BLOCKER END ==="

    private func makeHosts(_ body: String = "127.0.0.1 localhost\n") -> HostsFile {
        let path = makeTempDir() + "/hosts"
        writeText(path, body)
        return HostsFile(path: path)
    }

    private func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    func testMarkersMatchThePythonEngine() {
        XCTAssertEqual(HostsFile.blockStart, start)
        XCTAssertEqual(HostsFile.blockEnd, end)
    }

    func testBlockWritesExactlyWhatThePythonEngineWrote() throws {
        let hosts = makeHosts()
        try hosts.block(["example.com", "www.example.com"])
        XCTAssertEqual(readText(hosts.path), """
        127.0.0.1 localhost
        # === FOCUS BLOCKER START ===
        # Managed by focus — do not edit by hand.
        127.0.0.1\texample.com
        ::1\texample.com
        127.0.0.1\twww.example.com
        ::1\twww.example.com
        # === FOCUS BLOCKER END ===

        """)
        XCTAssertEqual(mode(hosts.path), 0o644)
    }

    func testBlockAndUnblockRoundTrip() throws {
        let hosts = makeHosts()
        XCTAssertFalse(try hosts.isBlocked())
        try hosts.block(["example.com", "www.example.com"])
        XCTAssertTrue(try hosts.isBlocked())

        try hosts.unblock()
        XCTAssertFalse(try hosts.isBlocked())
        XCTAssertEqual(readText(hosts.path), "127.0.0.1 localhost\n")
    }

    func testBlockIsIdempotent() throws {
        let hosts = makeHosts()
        try hosts.block(["example.com"])
        try hosts.block(["example.com"])
        let content = readText(hosts.path)
        XCTAssertEqual(count(start, in: content), 1)
        XCTAssertEqual(count("127.0.0.1\texample.com", in: content), 1)
    }

    func testBlockReplacesThePreviousList() throws {
        let hosts = makeHosts()
        try hosts.block(["old.com"])
        try hosts.block(["new.com"])
        let content = readText(hosts.path)
        XCTAssertFalse(content.contains("old.com"))
        XCTAssertTrue(content.contains("127.0.0.1\tnew.com"))
        XCTAssertEqual(count(start, in: content), 1)
    }

    func testDeduplicatesHosts() throws {
        let hosts = makeHosts()
        try hosts.block(["a.com", "a.com", "b.com"])
        XCTAssertEqual(count("127.0.0.1\ta.com", in: readText(hosts.path)), 1)
    }

    func testUnblockWhenAbsentLeavesFileAlone() throws {
        let hosts = makeHosts("127.0.0.1 localhost\n\n\n")
        try hosts.unblock()
        XCTAssertEqual(readText(hosts.path), "127.0.0.1 localhost\n\n\n")
    }

    func testMatchesDetectsDrift() throws {
        let hosts = makeHosts()
        XCTAssertFalse(try hosts.matches(["example.com"]))  // no block at all
        try hosts.block(["example.com"])
        XCTAssertTrue(try hosts.matches(["example.com"]))
        XCTAssertFalse(try hosts.matches(["example.com", "facebook.com"]))
        XCTAssertFalse(try hosts.matches([]))
    }

    func testRecognisesAndRemovesABlockWrittenByThePythonEngine() throws {
        let pythonBlock = "# === FOCUS BLOCKER START ===\n# Managed by focus — do not edit by hand.\n"
            + "127.0.0.1\tx.com\n::1\tx.com\n# === FOCUS BLOCKER END ===\n"
        let hosts = makeHosts("127.0.0.1 localhost\n" + pythonBlock)
        XCTAssertTrue(try hosts.isBlocked())
        XCTAssertTrue(try hosts.matches(["x.com"]))
        try hosts.unblock()
        XCTAssertEqual(readText(hosts.path), "127.0.0.1 localhost\n")
    }

    func testPreservesEverythingOutsideTheMarkers() throws {
        let before = "##\n# Host Database\n##\n127.0.0.1\tlocalhost\n255.255.255.255\tbroadcasthost\n::1             localhost\n\n# my own entry\n10.0.0.5 nas.local\n"
        let hosts = makeHosts(before)
        try hosts.block(["example.com"])
        // Another tool appends after our block.
        writeText(hosts.path, readText(hosts.path) + "192.168.1.9 docker.internal\n")
        try hosts.block(["example.com", "other.com"])
        let content = readText(hosts.path)
        XCTAssertTrue(content.hasPrefix(before))
        XCTAssertTrue(content.contains("192.168.1.9 docker.internal\n"))
        try hosts.unblock()
        XCTAssertEqual(readText(hosts.path), before + "192.168.1.9 docker.internal\n")
    }

    func testPreservesWindowsLineEndingsOutsideTheMarkers() throws {
        let hosts = makeHosts("127.0.0.1 localhost\r\n10.0.0.5 nas.local\r\n")
        try hosts.block(["example.com"])
        try hosts.unblock()
        XCTAssertEqual(readText(hosts.path), "127.0.0.1 localhost\r\n10.0.0.5 nas.local\r\n")
    }

    func testMissingFileIsTreatedAsEmpty() throws {
        let hosts = HostsFile(path: makeTempDir() + "/hosts")
        XCTAssertFalse(try hosts.isBlocked())
        try hosts.unblock()
        XCTAssertFalse(exists(hosts.path))
        try hosts.block(["example.com"])
        XCTAssertTrue(readText(hosts.path).hasPrefix(start + "\n"))
    }

    func testRefusesToRewriteAFileThatIsNotUTF8() throws {
        let hosts = makeHosts()
        let bytes = Data([0x31, 0x30, 0xFF, 0xFE, 0x0A])
        try bytes.write(to: URL(fileURLWithPath: hosts.path))
        XCTAssertThrowsError(try hosts.block(["example.com"]))
        XCTAssertThrowsError(try hosts.isBlocked())
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: hosts.path)), bytes)
    }

    // ---- a damaged block (start marker, no end marker) ----------------------

    func testBlockWithoutEndMarkerLosesOnlyFocusLines() throws {
        let hosts = makeHosts("127.0.0.1\tlocalhost\n" + start + "\n# Managed by focus — do not edit by hand.\n"
            + "127.0.0.1\tx.com\n::1\tx.com\n10.0.0.5 nas.local\n127.0.0.1\tmine.test\n# my note\n")
        try hosts.unblock()
        XCTAssertEqual(readText(hosts.path),
                       "127.0.0.1\tlocalhost\n10.0.0.5 nas.local\n127.0.0.1\tmine.test\n# my note\n")
    }

    func testBlockWithoutEndMarkerKeepsLinesThatOnlyLookSimilar() throws {
        // Not what focus writes: single-label name, space instead of tab, other address.
        for line in ["127.0.0.1\tlocalhost", "127.0.0.1 x.com", "0.0.0.0\tx.com", "127.0.0.1\tx.com alias.com"] {
            let hosts = makeHosts(start + "\n" + line + "\n::1\ty.com\n")
            try hosts.unblock()
            XCTAssertEqual(readText(hosts.path), line + "\n::1\ty.com\n", line)
        }
    }

    func testReblockingADamagedBlockKeepsTheUsersLines() throws {
        let hosts = makeHosts(start + "\n127.0.0.1\told.com\n10.0.0.5 nas.local\n")
        try hosts.block(["new.com"])
        XCTAssertEqual(readText(hosts.path),
                       "10.0.0.5 nas.local\n" + HostsFile.renderBlock(["new.com"]) + "\n")
    }

    func testAStartMarkerIsNotPairedWithAnEndMarkerBelongingToALaterBlock() throws {
        // Damaged block, the user's line, then a complete block.
        let hosts = makeHosts(start + "\n127.0.0.1\ta.com\n10.0.0.5 nas.local\n"
            + HostsFile.renderBlock(["b.com"]) + "\n")
        try hosts.unblock()
        XCTAssertEqual(readText(hosts.path), "10.0.0.5 nas.local\n")
    }

    // ---- injection defence in depth -----------------------------------------

    func testRenderNeverInjectsExtraLines() {
        // Even if a bad entry somehow reaches the renderer, it must not add lines.
        let block = HostsFile.renderBlock(["x.com\n1.2.3.4\tapple.com", "  ", "", "y.com extra.com"])
        XCTAssertFalse(block.contains("1.2.3.4"))
        XCTAssertFalse(block.contains("apple.com"))
        XCTAssertFalse(block.contains("extra.com"))
        XCTAssertEqual(count("\tx.com", in: block), 2)  // one line per sinkhole
        XCTAssertEqual(block.components(separatedBy: "\n").count, 2 + 4 + 1)
    }
}
