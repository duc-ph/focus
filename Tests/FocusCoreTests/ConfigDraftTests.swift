import XCTest
@testable import FocusCore

final class ConfigDraftTests: XCTestCase {
    func testDraftIsPrivateToTheUserAndRoundTrips() throws {
        let dir = makeTempDir()
        var config = Config(blocklist: ["mine.com"], alwaysBlocklist: ["always.com"])
        config.schedule.days = [5, 6]
        let draft = try ConfigDraft.write(config, directory: dir)
        XCTAssertEqual((draft.path as NSString).deletingLastPathComponent, dir)
        XCTAssertEqual(mode(draft.path), 0o600)
        XCTAssertEqual(try Config.load(path: draft.path), config)
        XCTAssertEqual(draft.sha256, sha256(ofFile: draft.path))
    }

    func testDraftNamesAreUnique() throws {
        let dir = makeTempDir()
        XCTAssertNotEqual(try ConfigDraft.write(Config(), directory: dir).path,
                          try ConfigDraft.write(Config(), directory: dir).path)
    }

    func testDigestIsLowercaseHexSHA256() {
        // The standard test vector for "abc".
        XCTAssertEqual(ConfigDraft.sha256(Data("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testInvalidConfigIsRejectedAndNothingIsWritten() throws {
        let dir = makeTempDir()
        XCTAssertThrowsError(try ConfigDraft.write(Config(blocklist: ["not a host"]), directory: dir)) { error in
            guard case FocusError.config = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir), [])
    }

    func testTheHelperAcceptsADraft() throws {
        let paths = makeInstalledLayout()
        let draft = try ConfigDraft.write(Config(blocklist: ["mine.com"]), directory: makeTempDir())
        // Exactly the command line the app builds for it.
        let line = try XCTUnwrap(AdminPrompt.commandLine(
            .importConfig(file: draft.path, sha256: draft.sha256), installedHelper: "/helper", bundledHelper: "/x"))
        let status = HelperCLI.run(arguments: Array(line.dropFirst()), isRoot: true, paths: paths,
                                   system: FakeSystem().system, out: { _ in }, err: { _ in })
        XCTAssertEqual(status, 0)
        XCTAssertEqual(try Config.load(path: paths.configFile).blocklist, ["mine.com"])
    }
}
