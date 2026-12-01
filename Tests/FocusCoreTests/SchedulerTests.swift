import XCTest
@testable import FocusCore

final class SchedulerTests: XCTestCase {
    private let everyDay = Array(0...6)

    func testInsideWorkHours() throws {
        let schedule = Schedule(workStart: "09:00", workEnd: "18:00", days: everyDay)
        // 2026-06-11 is a Thursday.
        XCTAssertTrue(try Scheduler.isWorkTime(schedule, now: localDate(2026, 6, 11, 9, 0)))
        XCTAssertTrue(try Scheduler.isWorkTime(schedule, now: localDate(2026, 6, 11, 13, 30)))
        XCTAssertTrue(try Scheduler.isWorkTime(schedule, now: localDate(2026, 6, 11, 17, 59, 59)))
        XCTAssertFalse(try Scheduler.isWorkTime(schedule, now: localDate(2026, 6, 11, 18, 0)))  // end is exclusive
        XCTAssertFalse(try Scheduler.isWorkTime(schedule, now: localDate(2026, 6, 11, 8, 59, 59)))
        XCTAssertFalse(try Scheduler.isWorkTime(schedule, now: localDate(2026, 6, 11, 22, 0)))
    }

    func testDayFiltering() throws {
        let weekdays = Schedule(workStart: "09:00", workEnd: "18:00", days: [0, 1, 2, 3, 4])
        XCTAssertFalse(try Scheduler.isWorkTime(weekdays, now: localDate(2026, 6, 13, 12, 0)))  // Saturday
        XCTAssertTrue(try Scheduler.isWorkTime(weekdays, now: localDate(2026, 6, 11, 12, 0)))   // Thursday
    }

    func testDayNumbersStartAtMonday() throws {
        let mondayOnly = Schedule(workStart: "09:00", workEnd: "18:00", days: [0])
        let sundayOnly = Schedule(workStart: "09:00", workEnd: "18:00", days: [6])
        let sunday = localDate(2026, 6, 14, 12, 0)
        let monday = localDate(2026, 6, 15, 12, 0)
        XCTAssertTrue(try Scheduler.isWorkTime(mondayOnly, now: monday))
        XCTAssertFalse(try Scheduler.isWorkTime(mondayOnly, now: sunday))
        XCTAssertTrue(try Scheduler.isWorkTime(sundayOnly, now: sunday))
        XCTAssertFalse(try Scheduler.isWorkTime(sundayOnly, now: monday))
    }

    func testOvernightWindow() throws {
        let night = Schedule(workStart: "22:00", workEnd: "06:00", days: everyDay)
        XCTAssertTrue(try Scheduler.isWorkTime(night, now: localDate(2026, 6, 11, 23, 0)))
        XCTAssertTrue(try Scheduler.isWorkTime(night, now: localDate(2026, 6, 11, 2, 0)))
        XCTAssertTrue(try Scheduler.isWorkTime(night, now: localDate(2026, 6, 11, 22, 0)))
        XCTAssertFalse(try Scheduler.isWorkTime(night, now: localDate(2026, 6, 11, 6, 0)))
        XCTAssertFalse(try Scheduler.isWorkTime(night, now: localDate(2026, 6, 11, 12, 0)))
    }

    func testZeroLengthWindowBlocksNothing() throws {
        let schedule = Schedule(workStart: "09:00", workEnd: "09:00", days: everyDay)
        XCTAssertFalse(try Scheduler.isWorkTime(schedule, now: localDate(2026, 6, 11, 9, 0)))
    }

    func testInvalidScheduleTimeThrowsInsteadOfSilentlyUnblocking() {
        let schedule = Schedule(workStart: "nonsense", workEnd: "18:00", days: everyDay)
        XCTAssertThrowsError(try Scheduler.isWorkTime(schedule, now: localDate(2026, 6, 11, 12, 0)))
    }
}
