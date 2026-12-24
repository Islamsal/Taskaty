import Foundation
import Testing
@testable import TaskatyCore

private final class DashboardTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: Date

    init(_ initial: Date) { self._now = initial }

    var now: Date {
        get { lock.lock(); defer { lock.unlock() }; return _now }
        set { lock.lock(); defer { lock.unlock() }; _now = newValue }
    }
}

@Suite("Dashboard Analytics Engine")
struct DashboardAnalyticsTests {
    private let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func makeDate(year: Int = 2026, month: Int = 12, day: Int, hour: Int = 10, minute: Int = 0) -> Date {
        utcCalendar.date(from: DateComponents(
            calendar: utcCalendar,
            timeZone: utcCalendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        ))!
    }

    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskatyDashboardTests-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("Week, Month, and Year aggregations satisfy completed + incomplete == total")
    func timeframeAggregationsAreExact() {
        let today = makeDate(year: 2026, month: 12, day: 24)
        var daily: [String: DailyCompletionRecord] = [:]

        // 3 days ago (inside week, month, year)
        let d3 = DashboardMetricsCalculator.dateKey(for: makeDate(day: 21), calendar: utcCalendar)
        daily[d3] = DailyCompletionRecord(
            dateKey: d3, completedCount: 3, totalCount: 4,
            thisDayCompleted: 2, twentyFourHourRescues: 1,
            progressionsFinished: 1, progressionStepsChecked: 3
        )

        // 15 days ago (inside month & year, outside 7-day week)
        let d15 = DashboardMetricsCalculator.dateKey(for: makeDate(day: 9), calendar: utcCalendar)
        daily[d15] = DailyCompletionRecord(
            dateKey: d15, completedCount: 2, totalCount: 5,
            thisDayCompleted: 2, twentyFourHourRescues: 0,
            progressionsFinished: 0, progressionStepsChecked: 1
        )

        // 120 days ago (inside year only)
        let d120Date = utcCalendar.date(byAdding: .day, value: -120, to: today)!
        let d120 = DashboardMetricsCalculator.dateKey(for: d120Date, calendar: utcCalendar)
        daily[d120] = DailyCompletionRecord(
            dateKey: d120, completedCount: 4, totalCount: 4,
            thisDayCompleted: 3, twentyFourHourRescues: 1,
            progressionsFinished: 1, progressionStepsChecked: 4
        )

        let week = DashboardMetricsCalculator.compute(
            timeframe: .week, activeTasks: [], dailyRecords: daily, recurringRecords: [:],
            now: today, calendar: utcCalendar
        )
        #expect(week.completedCount == 3)
        #expect(week.incompleteCount == 1)
        #expect(week.totalCount == 4)
        #expect(week.completedCount + week.incompleteCount == week.totalCount)
        #expect(abs(week.completionRatio - 0.75) < 0.0001)
        #expect(week.thisDayCompleted == 2)
        #expect(week.twentyFourHourRescues == 1)
        #expect(week.progressionsFinished == 1)
        #expect(week.progressionStepsChecked == 3)
        #expect(week.heatmapCells.count == 364)
        #expect(week.heatmapCells.filter(\.isInSelectedPeriod).count == 7)

        let month = DashboardMetricsCalculator.compute(
            timeframe: .month, activeTasks: [], dailyRecords: daily, recurringRecords: [:],
            now: today, calendar: utcCalendar
        )
        #expect(month.completedCount == 5)
        #expect(month.incompleteCount == 4)
        #expect(month.totalCount == 9)
        #expect(month.activeDaysInPeriod == 2)

        let year = DashboardMetricsCalculator.compute(
            timeframe: .year, activeTasks: [], dailyRecords: daily, recurringRecords: [:],
            now: today, calendar: utcCalendar
        )
        #expect(year.completedCount == 9)
        #expect(year.incompleteCount == 4)
        #expect(year.totalCount == 13)
        #expect(year.twentyFourHourRescues == 2)
        #expect(year.progressionsFinished == 2)
        #expect(year.progressionStepsChecked == 8)
    }

    @Test("Live Today merge reflects task completions, 24h rescues, and progression steps immediately")
    @MainActor
    func liveTodayMergeUpdatesImmediately() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clock = DashboardTestClock(makeDate(day: 24, hour: 11))
        let store = TaskStore(persistence: PersistenceManager(baseDirectoryURL: tempDir), calendar: utcCalendar, nowProvider: { clock.now }, startTimers: false)

        let empty = store.dashboardSnapshot(for: .week)
        #expect(empty.totalCount == 0)
        #expect(empty.completedCount == 0)
        #expect(empty.completionRatio == 0.0)
        #expect(empty.currentStreak == 0)
        #expect(empty.recurringTasks.isEmpty)

        let normal = try #require(store.addTask(title: "Focus block", period: .thisDay))
        let rescue = try #require(store.addTask(title: "Overnight fix", period: .twentyFourHours))
        let prog = try #require(store.addTask(title: "Release v1.2", period: .thisDay, isProgression: true, steps: ["Build", "Verify"]))

        // Complete normal, rescue, and 1 progression step
        store.toggleTaskCompletion(taskId: normal.id)
        store.toggleTaskCompletion(taskId: rescue.id)
        store.toggleProgressionStep(taskId: prog.id, stepId: prog.steps[0].id)

        let live = store.dashboardSnapshot(for: .week)
        #expect(live.totalCount == 3)
        #expect(live.completedCount == 2)
        #expect(live.incompleteCount == 1)
        #expect(live.thisDayCompleted == 1)
        #expect(live.twentyFourHourRescues == 1)
        #expect(live.progressionsFinished == 0)
        #expect(live.progressionStepsChecked == 1)
        #expect(live.currentStreak == 1)

        // Finish second progression step -> progressionsFinished increments to 1
        store.toggleProgressionStep(taskId: prog.id, stepId: prog.steps[1].id)
        let afterDone = store.dashboardSnapshot(for: .week)
        #expect(afterDone.completedCount == 3)
        #expect(afterDone.progressionsFinished == 1)
        #expect(afterDone.progressionStepsChecked == 2)
    }

    @Test("Midnight rollover commits yesterday permanently and survives 7-day archive pruning")
    @MainActor
    func midnightRolloverCommitsPermanently() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clock = DashboardTestClock(makeDate(day: 1, hour: 10))
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, calendar: utcCalendar, nowProvider: { clock.now }, startTimers: false)

        let task = try #require(store.addTask(title: "Daily review", period: .thisDay))
        store.toggleTaskCompletion(taskId: task.id)

        // Sweep Day 1 at Day 2 (archivedAt = Day 2)
        clock.now = makeDate(day: 2, hour: 10)
        _ = store.performExpirationSweep()
        #expect(store.tasks.isEmpty)
        #expect(store.archivedTasks.count == 1)

        // Jump forward to Day 13 -> Day 2 archived item is now > 7 days old and pruned!
        clock.now = makeDate(day: 13, hour: 10)
        _ = store.performExpirationSweep()
        #expect(store.tasks.isEmpty)
        #expect(store.archivedTasks.isEmpty)

        // Yet dailyRecords & recurringRecords MUST retain Day 1 permanently!
        let day1Key = DashboardMetricsCalculator.dateKey(for: makeDate(day: 1), calendar: utcCalendar)
        #expect(store.dailyRecords[day1Key]?.completedCount == 1)
        #expect(store.recurringRecords["daily review"]?.completedDateKeys == [day1Key])

        // Create same task title again on Day 13 -> auto-detected recurring task (>= 2 days)!
        let repeatTask = try #require(store.addTask(title: "Daily review", period: .thisDay))
        store.toggleTaskCompletion(taskId: repeatTask.id)

        let monthSnap = store.dashboardSnapshot(for: .month)
        #expect(monthSnap.completedCount == 2)
        #expect(monthSnap.recurringTasks.count == 1)
        #expect(monthSnap.recurringTasks.first?.title == "Daily review")
        #expect(monthSnap.recurringTasks.first?.plannedDays == 2)
        #expect(monthSnap.recurringTasks.first?.completedDays == 2)

        // Reload persists records cleanly
        let reloaded = TaskStore(persistence: persistence, calendar: utcCalendar, nowProvider: { clock.now }, startTimers: false)
        #expect(reloaded.dailyRecords[day1Key]?.completedCount == 1)
    }

    @Test("Streak preserves count before first task of today and breaks after a missed full day")
    func streakCalculationRules() {
        let today = makeDate(day: 24)
        var daily: [String: DailyCompletionRecord] = [:]

        // Historical run: days 10, 11, 12, 13 (4-day longest streak)
        for day in 10...13 {
            let key = DashboardMetricsCalculator.dateKey(for: makeDate(day: day), calendar: utcCalendar)
            daily[key] = DailyCompletionRecord(dateKey: key, completedCount: 1, totalCount: 1)
        }
        // Current run ending yesterday (days 22, 23; today 24 has 0 completed so far)
        for day in 22...23 {
            let key = DashboardMetricsCalculator.dateKey(for: makeDate(day: day), calendar: utcCalendar)
            daily[key] = DailyCompletionRecord(dateKey: key, completedCount: 2, totalCount: 2)
        }

        let beforeFirstCheck = DashboardMetricsCalculator.compute(
            timeframe: .month, activeTasks: [], dailyRecords: daily, recurringRecords: [:],
            now: today, calendar: utcCalendar
        )
        #expect(beforeFirstCheck.currentStreak == 2)
        #expect(beforeFirstCheck.longestStreak == 4)

        // Missing full day (today is 25, yesterday 24 had 0 completed) breaks current streak
        let nextDay = makeDate(day: 25)
        let afterMissedDay = DashboardMetricsCalculator.compute(
            timeframe: .month, activeTasks: [], dailyRecords: daily, recurringRecords: [:],
            now: nextDay, calendar: utcCalendar
        )
        #expect(afterMissedDay.currentStreak == 0)
        #expect(afterMissedDay.longestStreak == 4)
    }

    @Test("Legacy state.json without dailyRecords or recurringRecords decodes cleanly")
    func legacyPersistedStateDecodesCleanly() throws {
        let legacyJSON = Data(#"{"schemaVersion":1,"tasks":[],"archivedTasks":[],"settings":{"themeMode":"dark"}}"#.utf8)
        let decoded = try JSONDecoder().decode(PersistedState.self, from: legacyJSON)
        #expect(decoded.dailyRecords.isEmpty)
        #expect(decoded.recurringRecords.isEmpty)
    }
}
