import XCTest
@testable import FocusCore

final class AppLocationTests: XCTestCase {
    func testOnlyPathsInsideApplicationsCount() {
        XCTAssertTrue(AppLocation.isInApplications("/Applications/Focus.app/Contents/MacOS/Focus"))
        XCTAssertTrue(AppLocation.isInApplications("/Applications/Focus.app"))
        XCTAssertFalse(AppLocation.isInApplications("/Applications"))
        XCTAssertFalse(AppLocation.isInApplications("/ApplicationsEvil/Focus.app"))
        XCTAssertFalse(AppLocation.isInApplications("/Applications/../tmp/Focus.app"))
        XCTAssertFalse(AppLocation.isInApplications("/Volumes/Focus/Focus.app"))
        XCTAssertFalse(AppLocation.isInApplications("/Users/sam/Applications/Focus.app"))
        XCTAssertFalse(AppLocation.isInApplications("Applications/Focus.app"))
    }

    func testOnlyTheSamePathAndVersionIsTheSameCopy() {
        let path = "/Applications/Focus.app"
        func same(_ runningPath: String?, _ runningVersion: String?) -> Bool {
            AppLocation.isSameCopy(runningPath: runningPath, runningVersion: runningVersion,
                                   path: path, version: "2.0.0")
        }
        XCTAssertTrue(same(path, "2.0.0"))
        XCTAssertFalse(same(path, "1.1.0"), "the old app, still running from the same place")
        XCTAssertFalse(same("/Users/sam/Applications/Focus.app", "2.0.0"))
        // If either cannot be found out, do not assume it is this copy.
        XCTAssertFalse(same(nil, "2.0.0"))
        XCTAssertFalse(same(path, nil))
    }

    func testACopyStartedBeforeTheAppWasReplacedIsALeftover() {
        let placed = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(AppLocation.isLeftover(launched: placed - 60, placed: placed))
        XCTAssertFalse(AppLocation.isLeftover(launched: placed + 1, placed: placed))
        XCTAssertFalse(AppLocation.isLeftover(launched: nil, placed: placed))
        XCTAssertFalse(AppLocation.isLeftover(launched: placed - 60, placed: nil))
    }

    func testPlacedAtIsWhenTheFileArrivedNotWhenItWasLastEdited() throws {
        let file = makeTempDir() + "/Focus"
        let before = Date() - 2
        writeText(file, "x")
        // An old modification date, as a file copied out of a disk image has.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)],
                                              ofItemAtPath: file)
        let placed = try XCTUnwrap(AppLocation.placedAt(file))
        XCTAssertGreaterThan(placed, before)
        XCTAssertNil(AppLocation.placedAt(file + "-missing"))
    }
}
