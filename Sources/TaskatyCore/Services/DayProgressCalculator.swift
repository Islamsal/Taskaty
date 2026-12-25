import Foundation

/// Calculates local day progress, next midnight boundary, and pre-midnight alert windows.
public struct DayProgressCalculator: Sendable {
    /// Default pre-midnight warning window in hours (3 hours prior to local 12:00 AM).
    public static let defaultPreMidnightThresholdHours: Double = 3.0

    /// Returns the start of the current local day (`00:00:00`).
    public static func startOfDay(for date: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: date)
    }

    /// Returns the exact next local midnight (`00:00:00` of the following calendar day).
    /// Handles 23-hour and 25-hour Daylight Saving Time transitions, including midnight-DST spring-forward.
    public static func nextMidnight(after date: Date = Date(), calendar: Calendar = .current) -> Date {
        let dayStart = calendar.startOfDay(for: date)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
            return dayStart.addingTimeInterval(86_400)
        }
        return calendar.startOfDay(for: nextDay)
    }

    /// Returns the exact fraction (`0.0 ... 1.0`) of the current local day elapsed from `00:00` to `24:00`.
    public static func dayProgress(for date: Date = Date(), calendar: Calendar = .current) -> Double {
        let dayStart = startOfDay(for: date, calendar: calendar)
        let dayEnd = nextMidnight(after: date, calendar: calendar)
        let totalDuration = dayEnd.timeIntervalSince(dayStart)
        guard totalDuration > 0 else { return 0.0 }
        let elapsed = date.timeIntervalSince(dayStart)
        return min(max(elapsed / totalDuration, 0.0), 1.0)
    }

    /// Returns the number of seconds remaining until the next local midnight (strictly `> 0`).
    public static func timeUntilMidnight(from date: Date = Date(), calendar: Calendar = .current) -> TimeInterval {
        max(0, nextMidnight(after: date, calendar: calendar).timeIntervalSince(date))
    }

    /// Returns `true` when `date` falls within `thresholdHours` prior to the next local midnight
    /// (strictly `> 0` and `<= thresholdHours * 3600` seconds remaining).
    ///
    /// Examples with default `thresholdHours = 3.0`:
    /// - `20:59:59` -> `10801s` remaining -> `false`
    /// - `21:00:00` -> `10800s` remaining -> `true`
    /// - `23:59:59` -> `1s` remaining -> `true`
    /// - `00:00:00` -> `86400s` remaining -> `false`
    public static func isWithinPreMidnightWindow(
        date: Date = Date(),
        thresholdHours: Double = defaultPreMidnightThresholdHours,
        calendar: Calendar = .current
    ) -> Bool {
        guard thresholdHours.isFinite, thresholdHours > 0 else { return false }
        let remaining = timeUntilMidnight(from: date, calendar: calendar)
        let thresholdSeconds = thresholdHours * 3600.0
        return remaining > 0 && remaining <= thresholdSeconds
    }

    /// Human-readable remaining duration until next local midnight (e.g. `"2h 15m"`).
    public static func formattedTimeUntilMidnight(
        from date: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        TaskPeriod.formatDuration(timeUntilMidnight(from: date, calendar: calendar))
    }
}
