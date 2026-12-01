import Foundation

public enum Scheduler {
    /// True if `now` falls inside the work window on a scheduled day.
    /// Supports windows that wrap past midnight (e.g. 22:00-06:00).
    /// Throws if the schedule's times are not valid "HH:MM".
    public static func isWorkTime(_ schedule: Schedule, now: Date) throws -> Bool {
        let start = try Schedule.minutesOfDay(schedule.workStart)
        let end = try Schedule.minutesOfDay(schedule.workEnd)
        let (weekday, current) = LocalTime.weekdayAndMinutes(now)

        if !schedule.days.contains(weekday) { return false }
        if start == end { return false }  // zero-length window blocks nothing
        if start < end { return start <= current && current < end }
        return current >= start || current < end  // overnight window
    }
}
