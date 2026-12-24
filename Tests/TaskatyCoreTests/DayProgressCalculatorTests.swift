import Foundation
import Testing
@testable import TaskatyCore

@Suite("DayProgressCalculator & TaskPeriod")
struct DayProgressCalculatorTests {
    private let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func makeDate(
        year: Int = 2026,
        month: Int = 6,
        day: Int = 15,
        hour: Int,
        minute: Int,
        second: Int
    ) -> Date {
        let components = DateComponents(
            calendar: utcCalendar,
            timeZone: utcCalendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )
        return utcCalendar.date(from: components)!
    }

    @Test("Day progress accuracy at midnight, quarter-day, noon, and 23:59:59")
    func dayProgressBoundaries() {
        let midnight = makeDate(hour: 0, minute: 0, second: 0)
        let sixAM = makeDate(hour: 6, minute: 0, second: 0)
        let noon = makeDate(hour: 12, minute: 0, second: 0)
        let sixPM = makeDate(hour: 18, minute: 0, second: 0)
        let almostMidnight = makeDate(hour: 23, minute: 59, second: 59)

        #expect(abs(DayProgressCalculator.dayProgress(for: midnight, calendar: utcCalendar) - 0.0) < 0.0001)
        #expect(abs(DayProgressCalculator.dayProgress(for: sixAM, calendar: utcCalendar) - 0.25) < 0.0001)
        #expect(abs(DayProgressCalculator.dayProgress(for: noon, calendar: utcCalendar) - 0.5) < 0.0001)
        #expect(abs(DayProgressCalculator.dayProgress(for: sixPM, calendar: utcCalendar) - 0.75) < 0.0001)

        let endProgress = DayProgressCalculator.dayProgress(for: almostMidnight, calendar: utcCalendar)
        #expect(endProgress > 0.999)
        #expect(endProgress < 1.0)
        #expect(abs(endProgress - (86399.0 / 86400.0)) < 0.00001)
    }

    @Test("Pre-midnight 3-hour window boundaries: 20:59:59, 21:00:00, 23:59:59, 00:00:00")
    func preMidnightThreeHourWindowDetection() {
        let beforeWindow = makeDate(hour: 20, minute: 59, second: 59)
        let exactWindowStart = makeDate(hour: 21, minute: 0, second: 0)
        let lateNight = makeDate(hour: 22, minute: 30, second: 0)
        let lastSecond = makeDate(hour: 23, minute: 59, second: 59)
        let exactMidnight = makeDate(day: 16, hour: 0, minute: 0, second: 0)

        #expect(!DayProgressCalculator.isWithinPreMidnightWindow(date: beforeWindow, calendar: utcCalendar))
        #expect(DayProgressCalculator.isWithinPreMidnightWindow(date: exactWindowStart, calendar: utcCalendar))
        #expect(DayProgressCalculator.isWithinPreMidnightWindow(date: lateNight, calendar: utcCalendar))
        #expect(DayProgressCalculator.isWithinPreMidnightWindow(date: lastSecond, calendar: utcCalendar))
        #expect(!DayProgressCalculator.isWithinPreMidnightWindow(date: exactMidnight, calendar: utcCalendar))
    }

    @Test("Next midnight and TaskPeriod deadline math")
    func nextMidnightAndTaskPeriodDeadlines() {
        let afternoon = makeDate(day: 15, hour: 15, minute: 30, second: 0)
        let expectedMidnight = makeDate(day: 16, hour: 0, minute: 0, second: 0)

        #expect(TaskPeriod.thisDay.deadline(from: afternoon, calendar: utcCalendar) == expectedMidnight)
        #expect(TaskPeriod.twentyFourHours.deadline(from: afternoon, calendar: utcCalendar) == makeDate(day: 16, hour: 15, minute: 30, second: 0))
        #expect(TaskPeriod.customHours(6).deadline(from: afternoon, calendar: utcCalendar) == makeDate(day: 15, hour: 21, minute: 30, second: 0))
    }

    @Test("Custom hours normalization and remaining time labels")
    func customHoursNormalizationAndDescriptions() {
        #expect(TaskPeriod.customHours(0).normalized == .customHours(1))
        #expect(TaskPeriod.customHours(-5).normalized == .customHours(1))
        #expect(TaskPeriod.customHours(500).normalized == .customHours(168))
        #expect(TaskPeriod.customHours(1).displayLabel == "1 Hour")
        #expect(TaskPeriod.customHours(4).displayLabel == "4 Hours")
        #expect(TaskPeriod.thisDay.displayLabel == "This Day")
        #expect(TaskPeriod.twentyFourHours.displayLabel == "24 Hours")

        let created = makeDate(hour: 10, minute: 0, second: 0)
        let now = makeDate(hour: 11, minute: 45, second: 0)
        #expect(TaskPeriod.customHours(4).remainingDescription(now: now, createdAt: created, calendar: utcCalendar) == "2h 15m left")

        let expiredNow = makeDate(hour: 14, minute: 0, second: 0)
        #expect(TaskPeriod.customHours(4).remainingDescription(now: expiredNow, createdAt: created, calendar: utcCalendar) == "Expired")
    }
}
