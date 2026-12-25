import Foundation

/// Pure, deterministic calculator deriving honest Dashboard metrics, streaks,
/// 52-week monochrome consistency heatmap cells, and auto-detected recurring tasks
/// directly from stored daily records and live active tasks.
public struct DashboardMetricsCalculator: Sendable {
    /// Maximum days retained for daily & recurring history maps (comfortably exceeds 52 weeks).
    public static let maxHistoryRetentionDays: Int = 400
    /// Number of full weeks displayed in the consistency heatmap (52 * 7 = 364 days).
    public static let heatmapWeeks: Int = 52
    public static let heatmapTotalDays: Int = heatmapWeeks * 7

    /// Returns a Gregorian calendar locked to `calendar.timeZone` so non-Gregorian system calendars
    /// (Hijri, Buddhist, Japanese) never corrupt or wipe persisted `"yyyy-MM-dd"` Dashboard history.
    private static func gregorianCalendar(from calendar: Calendar) -> Calendar {
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = calendar.timeZone
        greg.locale = calendar.locale
        return greg
    }

    /// Formats a date as a stable Gregorian local calendar key `"yyyy-MM-dd"`.
    public static func dateKey(for date: Date, calendar: Calendar = .current) -> String {
        let greg = gregorianCalendar(from: calendar)
        let components = greg.dateComponents([.year, .month, .day], from: date)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let day = components.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Parses a strictly valid `"yyyy-MM-dd"` Gregorian key back into local start-of-day `Date`.
    /// Rejects overflowing or malformed dates (e.g. `"2026-02-30"`, `"2026-99-99"`).
    public static func date(fromKey key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1970...9999).contains(year),
              (1...12).contains(month),
              (1...31).contains(day) else {
            return nil
        }
        let greg = gregorianCalendar(from: calendar)
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 0
        components.minute = 0
        components.second = 0
        components.timeZone = greg.timeZone
        guard let parsed = greg.date(from: components),
              dateKey(for: parsed, calendar: greg) == key else {
            return nil
        }
        return greg.startOfDay(for: parsed)
    }

    /// Commits a collection of newly expired/archived tasks into persisted `dailyRecords`
    /// and `recurringRecords` keyed by each task's creation day.
    public static func commitTasks(
        _ tasks: [TaskItem],
        into dailyRecords: inout [String: DailyCompletionRecord],
        recurringRecords: inout [String: RecurringTitleRecord],
        calendar: Calendar = .current
    ) {
        for task in tasks {
            let key = dateKey(for: task.createdAt, calendar: calendar)
            var record = dailyRecords[key] ?? DailyCompletionRecord(dateKey: key)
            record.totalCount += 1
            if task.isCompleted {
                record.completedCount += 1
                if task.period == .thisDay {
                    record.thisDayCompleted += 1
                } else {
                    record.twentyFourHourRescues += 1
                }
                if task.isProgression {
                    record.progressionsFinished += 1
                }
            }
            if task.isProgression {
                record.progressionStepsChecked += task.completedStepCount
            }
            dailyRecords[key] = record

            let normalized = TaskPredictionEngine.normalizeKey(task.title)
            if !normalized.isEmpty {
                var recurring = recurringRecords[normalized] ?? RecurringTitleRecord(
                    normalizedKey: normalized,
                    title: task.title
                )
                recurring.title = task.title
                insertUniqueSorted(key, into: &recurring.plannedDateKeys)
                if task.isCompleted {
                    insertUniqueSorted(key, into: &recurring.completedDateKeys)
                }
                recurringRecords[normalized] = recurring
            }
        }
    }

    /// Prunes persisted daily & recurring records older than `maxDays`, in the future,
    /// or with invalid/malformed date keys relative to `referenceDate`.
    public static func pruneRecords(
        dailyRecords: inout [String: DailyCompletionRecord],
        recurringRecords: inout [String: RecurringTitleRecord],
        referenceDate: Date = Date(),
        maxDays: Int = maxHistoryRetentionDays,
        calendar: Calendar = .current
    ) {
        let greg = gregorianCalendar(from: calendar)
        let todayStart = greg.startOfDay(for: referenceDate)
        guard let cutoffDate = greg.date(byAdding: .day, value: -maxDays, to: todayStart) else {
            return
        }
        let cutoffKey = dateKey(for: cutoffDate, calendar: greg)
        let todayKey = dateKey(for: todayStart, calendar: greg)

        func isValidRetainedKey(_ key: String) -> Bool {
            key >= cutoffKey && key <= todayKey && date(fromKey: key, calendar: greg) != nil
        }

        dailyRecords = dailyRecords.filter { isValidRetainedKey($0.key) }

        var prunedRecurring: [String: RecurringTitleRecord] = [:]
        for (normalizedKey, var entry) in recurringRecords {
            let validPlanned = Set(entry.plannedDateKeys.filter(isValidRetainedKey))
            let validCompleted = Set(entry.completedDateKeys.filter(isValidRetainedKey)).intersection(validPlanned)
            if !validPlanned.isEmpty {
                entry.plannedDateKeys = validPlanned.sorted()
                entry.completedDateKeys = validCompleted.sorted()
                prunedRecurring[normalizedKey] = entry
            }
        }
        recurringRecords = prunedRecurring
    }

    /// Computes a complete `DashboardSnapshot` by merging persisted history with live `activeTasks`.
    public static func compute(
        timeframe: DashboardTimeframe,
        activeTasks: [TaskItem],
        dailyRecords: [String: DailyCompletionRecord],
        recurringRecords: [String: RecurringTitleRecord],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> DashboardSnapshot {
        let greg = gregorianCalendar(from: calendar)
        let todayStart = greg.startOfDay(for: now)
        let todayKey = dateKey(for: todayStart, calendar: greg)

        // 1. Live merge active tasks by their creation date key (without mutating persisted maps)
        var mergedDaily = dailyRecords.filter { key, _ in
            key <= todayKey && date(fromKey: key, calendar: greg) != nil
        }
        var mergedRecurring = recurringRecords
        commitTasks(activeTasks, into: &mergedDaily, recurringRecords: &mergedRecurring, calendar: greg)

        // 2. Determine selected timeframe bounds (inclusive start/end days ending today)
        let (periodStart, periodEnd, totalDaysInPeriod, dateRangeLabel, periodDaysLabel) = periodBounds(
            for: timeframe,
            todayStart: todayStart,
            calendar: greg
        )
        let periodStartKey = dateKey(for: periodStart, calendar: greg)
        let periodEndKey = dateKey(for: periodEnd, calendar: greg)

        // 3. Aggregate selected timeframe metrics
        var completedCount = 0
        var totalCount = 0
        var thisDayCompleted = 0
        var twentyFourHourRescues = 0
        var progressionsFinished = 0
        var progressionStepsChecked = 0
        var activeDaysInPeriod = 0

        for (key, rec) in mergedDaily where key >= periodStartKey && key <= periodEndKey {
            completedCount += rec.completedCount
            totalCount += rec.totalCount
            thisDayCompleted += rec.thisDayCompleted
            twentyFourHourRescues += rec.twentyFourHourRescues
            progressionsFinished += rec.progressionsFinished
            progressionStepsChecked += rec.progressionStepsChecked
            if rec.completedCount > 0 {
                activeDaysInPeriod += 1
            }
        }

        let incompleteCount = max(0, totalCount - completedCount)
        let completionRatio = totalCount > 0 ? min(max(Double(completedCount) / Double(totalCount), 0.0), 1.0) : 0.0

        // 4. Build 52-week (364-day) monochrome heatmap ending on today's day
        let heatmapStart = greg.date(byAdding: .day, value: -(heatmapTotalDays - 1), to: todayStart) ?? todayStart
        var heatmapCells: [HeatmapCell] = []
        heatmapCells.reserveCapacity(heatmapTotalDays)

        for offset in 0..<heatmapTotalDays {
            let cellDate = greg.date(byAdding: .day, value: offset, to: heatmapStart) ?? todayStart
            let key = dateKey(for: cellDate, calendar: greg)
            let rec = mergedDaily[key]
            let cellCompleted = rec?.completedCount ?? 0
            let cellTotal = rec?.totalCount ?? 0
            let ratio = cellTotal > 0 ? min(max(Double(cellCompleted) / Double(cellTotal), 0.0), 1.0) : 0.0
            let level = intensityLevel(completed: cellCompleted, total: cellTotal, ratio: ratio)

            heatmapCells.append(
                HeatmapCell(
                    dateKey: key,
                    date: cellDate,
                    completedCount: cellCompleted,
                    totalCount: cellTotal,
                    ratio: ratio,
                    intensityLevel: level,
                    isInSelectedPeriod: key >= periodStartKey && key <= periodEndKey,
                    isToday: key == todayKey
                )
            )
        }

        // 5. Compute honest current & longest streaks
        let (currentStreak, longestStreak) = computeStreaks(
            mergedDaily: mergedDaily,
            todayStart: todayStart,
            calendar: greg
        )

        // 6. Auto-detect recurring tasks (planned on >= 2 distinct observed days)
        let recurringTasks: [RecurringTaskSummary] = mergedRecurring.values
            .compactMap { entry -> RecurringTaskSummary? in
                let plannedDays = entry.plannedDateKeys.count
                guard plannedDays >= 2 else { return nil }
                let completedDays = entry.completedDateKeys.count
                let ratio = min(max(Double(completedDays) / Double(plannedDays), 0.0), 1.0)
                return RecurringTaskSummary(
                    normalizedKey: entry.normalizedKey,
                    title: entry.title,
                    completedDays: completedDays,
                    plannedDays: plannedDays,
                    ratio: ratio
                )
            }
            .sorted { lhs, rhs in
                if lhs.plannedDays != rhs.plannedDays {
                    return lhs.plannedDays > rhs.plannedDays
                }
                if abs(lhs.ratio - rhs.ratio) > 0.0001 {
                    return lhs.ratio > rhs.ratio
                }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            .prefix(5)
            .map { $0 }

        return DashboardSnapshot(
            timeframe: timeframe,
            dateRangeLabel: dateRangeLabel,
            periodDaysLabel: periodDaysLabel,
            completedCount: completedCount,
            incompleteCount: incompleteCount,
            totalCount: totalCount,
            completionRatio: completionRatio,
            thisDayCompleted: thisDayCompleted,
            twentyFourHourRescues: twentyFourHourRescues,
            progressionsFinished: progressionsFinished,
            progressionStepsChecked: progressionStepsChecked,
            currentStreak: currentStreak,
            longestStreak: longestStreak,
            activeDaysInPeriod: activeDaysInPeriod,
            totalDaysInPeriod: totalDaysInPeriod,
            heatmapCells: heatmapCells,
            recurringTasks: recurringTasks
        )
    }

    // MARK: - Private Helpers

    private static func intensityLevel(completed: Int, total: Int, ratio: Double) -> Int {
        guard total > 0, completed > 0 else { return 0 }
        if ratio >= 0.999 { return 4 }
        if ratio >= 0.66 { return 3 }
        if ratio >= 0.34 { return 2 }
        return 1
    }

    private static func computeStreaks(
        mergedDaily: [String: DailyCompletionRecord],
        todayStart: Date,
        calendar: Calendar
    ) -> (current: Int, longest: Int) {
        let completedKeys = Set(mergedDaily.compactMap { key, rec in
            rec.completedCount > 0 ? key : nil
        })
        guard !completedKeys.isEmpty else { return (0, 0) }

        // Current streak: preserve streak before first task check of today by starting at yesterday if today is 0.
        let todayKey = dateKey(for: todayStart, calendar: calendar)
        var cursor: Date
        if completedKeys.contains(todayKey) {
            cursor = todayStart
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart),
                  completedKeys.contains(dateKey(for: yesterday, calendar: calendar)) {
            cursor = yesterday
        } else {
            cursor = todayStart
        }

        var currentStreak = 0
        if completedKeys.contains(dateKey(for: cursor, calendar: calendar)) {
            while completedKeys.contains(dateKey(for: cursor, calendar: calendar)) {
                currentStreak += 1
                guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            }
        }

        // Longest streak across all stored completed dates (deduplicated).
        let sortedDates = Array(Set(completedKeys.compactMap { date(fromKey: $0, calendar: calendar) })).sorted()
        var longestStreak = 0
        var runningStreak = 0
        var previousDate: Date?

        for currentDate in sortedDates {
            if let prev = previousDate,
               let expectedNext = calendar.date(byAdding: .day, value: 1, to: prev),
               calendar.isDate(currentDate, inSameDayAs: expectedNext) {
                runningStreak += 1
            } else {
                runningStreak = 1
            }
            if runningStreak > longestStreak {
                longestStreak = runningStreak
            }
            previousDate = currentDate
        }

        return (currentStreak, longestStreak)
    }

    private static func periodBounds(
        for timeframe: DashboardTimeframe,
        todayStart: Date,
        calendar: Calendar
    ) -> (start: Date, end: Date, daysCount: Int, rangeLabel: String, daysLabel: String) {
        let shortFormatter = DateFormatter()
        shortFormatter.calendar = calendar
        shortFormatter.timeZone = calendar.timeZone
        shortFormatter.dateFormat = "MMM d"

        let fullFormatter = DateFormatter()
        fullFormatter.calendar = calendar
        fullFormatter.timeZone = calendar.timeZone
        fullFormatter.dateFormat = "MMM d, yyyy"

        let monthFormatter = DateFormatter()
        monthFormatter.calendar = calendar
        monthFormatter.timeZone = calendar.timeZone
        monthFormatter.dateFormat = "MMMM yyyy"

        switch timeframe {
        case .week:
            let start = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
            let range = "\(shortFormatter.string(from: start)) – \(fullFormatter.string(from: todayStart))"
            return (start, todayStart, 7, range, "This Week · 7 days")

        case .month:
            let components = calendar.dateComponents([.year, .month], from: todayStart)
            let start = calendar.date(from: components) ?? todayStart
            let days = max(1, (calendar.dateComponents([.day], from: start, to: todayStart).day ?? 0) + 1)
            let label = monthFormatter.string(from: todayStart)
            let unit = days == 1 ? "day" : "days"
            return (start, todayStart, days, label, "This Month · \(days) \(unit)")

        case .year:
            let year = calendar.component(.year, from: todayStart)
            var startComponents = DateComponents()
            startComponents.year = year
            startComponents.month = 1
            startComponents.day = 1
            startComponents.timeZone = calendar.timeZone
            let start = calendar.date(from: startComponents) ?? todayStart
            let days = max(1, (calendar.dateComponents([.day], from: start, to: todayStart).day ?? 0) + 1)
            let unit = days == 1 ? "day" : "days"
            return (start, todayStart, days, "\(year)", "This Year · \(days) \(unit)")
        }
    }

    private static func insertUniqueSorted(_ value: String, into array: inout [String]) {
        guard !array.contains(value) else { return }
        array.append(value)
        array.sort()
    }
}
