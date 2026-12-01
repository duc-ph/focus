import XCTest
@testable import FocusCore

final class SitesTests: XCTestCase {
    // ---- tidy ----------------------------------------------------------------

    func testTidyTurnsAPastedAddressIntoASiteName() {
        for (typed, name) in [
            ("messenger.com", "messenger.com"),
            ("www.messenger.com", "messenger.com"),
            ("  Messenger.COM  ", "messenger.com"),
            ("https://www.messenger.com/t/123?x=1#top", "messenger.com"),
            ("http://reddit.com", "reddit.com"),
            ("reddit.com/r/swift", "reddit.com"),
            ("example.com:8443", "example.com"),
            ("example.com.", "example.com"),
            ("https://user@example.com/path", "example.com"),
            ("web.whatsapp.com", "web.whatsapp.com"),
        ] {
            XCTAssertEqual(Sites.tidy(typed), name, typed)
        }
    }

    func testTidyLeavesWhatItCannotUnderstandForValidationToReject() {
        XCTAssertEqual(Sites.tidy("not a host"), "not a host")
        XCTAssertEqual(Sites.tidy("www.com"), "www.com")
        XCTAssertFalse(Config.isValidHostname(Sites.tidy("x.com\n1.2.3.4 apple.com")))
    }

    // ---- names ---------------------------------------------------------------

    func testNamesShowsEachSiteOnce() {
        XCTAssertEqual(
            Sites.names(["facebook.com", "www.facebook.com", "WWW.x.com", "x.com", "www.only.com"]),
            ["facebook.com", "x.com", "only.com"])
    }

    func testNamesHidesAnAddressItsMainSiteAlreadyCovers() {
        XCTAssertEqual(Sites.names(["whatsapp.com", "web.whatsapp.com", "m.facebook.com"]),
                       ["whatsapp.com", "m.facebook.com"])
        XCTAssertEqual(Sites.names(["web.whatsapp.com", "whatsapp.com"]), ["whatsapp.com"])
    }

    func testNamesDropsBlankLines() {
        XCTAssertEqual(Sites.names(["", "  ", "a.com"]), ["a.com"])
    }

    // ---- hosts ---------------------------------------------------------------

    func testEverySiteIsBlockedWithAndWithoutWww() {
        XCTAssertEqual(Sites.hosts(for: ["example.com", "other.org"]),
                       ["example.com", "www.example.com", "other.org", "www.other.org"])
    }

    func testAnOldListWithBothFormsGivesTheSameHostsOnce() {
        XCTAssertEqual(Sites.hosts(for: ["example.com", "www.example.com"]),
                       ["example.com", "www.example.com"])
        XCTAssertEqual(Sites.hosts(for: ["www.example.com"]), ["example.com", "www.example.com"])
    }

    func testPopularSitesBringTheirKnownExtraAddresses() {
        let facebook = Sites.hosts(for: ["facebook.com"])
        XCTAssertEqual(Array(facebook.prefix(2)), ["facebook.com", "www.facebook.com"])
        XCTAssertTrue(facebook.contains("m.facebook.com"))
        XCTAssertTrue(Sites.hosts(for: ["reddit.com"]).contains("old.reddit.com"))
        XCTAssertTrue(Sites.hosts(for: ["youtube.com"]).contains("m.youtube.com"))
        XCTAssertTrue(Sites.hosts(for: ["whatsapp.com"]).contains("web.whatsapp.com"))
        XCTAssertTrue(Sites.hosts(for: ["telegram.org"]).contains("web.telegram.org"))
    }

    func testEveryHostIsAValidHostname() {
        let all = Sites.hosts(for: Config.defaultAlwaysSites + Config.defaultScheduledSites + Array(Sites.extraAddresses.keys))
        XCTAssertTrue(all.allSatisfy(Config.isValidHostname))
        XCTAssertEqual(Set(all).count, all.count)
    }

    // ---- the default lists ---------------------------------------------------

    func testTheDefaultListsNameEachSiteOnce() {
        let all = Config.defaultAlwaysSites + Config.defaultScheduledSites
        XCTAssertEqual(Sites.names(all), all)
    }
}
