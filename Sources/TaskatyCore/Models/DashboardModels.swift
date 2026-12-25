import Foundation

/// Selectable timeframe window for the Dashboard analytics view.
public enum DashboardTimeframe: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case week
    case month
    case year

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .week: return "This Week"
        case .month: return "This Month"
        case .year: return "This Year"
        }
    }
}

/// Persisted daily aggregate committed permanently on expiration sweeps so long-term
/// Dashboard history remains accurate well past the 7-day archive retention window.
public struct DailyCompletionRecord: Codable, Equatable, Hashable, Sendable {
    /// Local calendar date key in `"yyyy-MM-dd"` format.
    public var dateKey: String
    public var completedCount: Int
    public var totalCount: Int
    public var thisDayCompleted: Int
    /// Completed tasks whose period was `.twentyFourHours` or `.customHours`.
    public var twentyFourHourRescues: Int
    public var progressionsFinished: Int
    public var progressionStepsChecked: Int

    public init(
        dateKey: String,
        completedCount: Int = 0,
        totalCount: Int = 0,
        thisDayCompleted: Int = 0,
        twentyFourHourRescues: Int = 0,
        progressionsFinished: Int = 0,
        progressionStepsChecked: Int = 0
    ) {
        self.dateKey = dateKey
        self.totalCount = max(0, totalCount)
        self.completedCount = min(max(0, completedCount), self.totalCount > 0 ? self.totalCount : max(0, completedCount))
        self.thisDayCompleted = min(max(0, thisDayCompleted), self.completedCount)
        self.twentyFourHourRescues = min(max(0, twentyFourHourRescues), self.completedCount)
        self.progressionsFinished = min(max(0, progressionsFinished), self.completedCount)
        self.progressionStepsChecked = max(0, progressionStepsChecked)
    }

    private enum CodingKeys: String, CodingKey {
        case dateKey
        case completedCount
        case totalCount
        case thisDayCompleted
        case twentyFourHourRescues
        case progressionsFinished
        case progressionStepsChecked
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let dateKey = (try? container.decodeIfPresent(String.self, forKey: .dateKey)) ?? ""
        let rawTotal = max(0, (try? container.decodeIfPresent(Int.self, forKey: .totalCount)) ?? 0)
        let rawCompleted = max(0, (try? container.decodeIfPresent(Int.self, forKey: .completedCount)) ?? 0)
        let clampedCompleted = min(rawCompleted, rawTotal)
        let rawThisDay = max(0, (try? container.decodeIfPresent(Int.self, forKey: .thisDayCompleted)) ?? 0)
        let rawRescues = max(0, (try? container.decodeIfPresent(Int.self, forKey: .twentyFourHourRescues)) ?? 0)
        let rawProgFinished = max(0, (try? container.decodeIfPresent(Int.self, forKey: .progressionsFinished)) ?? 0)
        let rawProgSteps = max(0, (try? container.decodeIfPresent(Int.self, forKey: .progressionStepsChecked)) ?? 0)

        self.dateKey = dateKey
        self.totalCount = rawTotal
        self.completedCount = clampedCompleted
        self.thisDayCompleted = min(rawThisDay, clampedCompleted)
        self.twentyFourHourRescues = min(rawRescues, clampedCompleted)
        self.progressionsFinished = min(rawProgFinished, clampedCompleted)
        self.progressionStepsChecked = rawProgSteps
    }

    public var completionRatio: Double {
        guard totalCount > 0 else { return 0.0 }
        return min(max(Double(completedCount) / Double(totalCount), 0.0), 1.0)
    }
}

/// Observed multi-day occurrence history for a task title, keyed automatically by normalized title
/// so recurring habits surface without any manual tagging.
public struct RecurringTitleRecord: Codable, Equatable, Hashable, Sendable {
    public var normalizedKey: String
    public var title: String
    /// Sorted unique local `"yyyy-MM-dd"` date keys where this task existed.
    public var plannedDateKeys: [String]
    /// Sorted unique local `"yyyy-MM-dd"` date keys where this task was completed.
    public var completedDateKeys: [String]

    public init(
        normalizedKey: String,
        title: String,
        plannedDateKeys: [String] = [],
        completedDateKeys: [String] = []
    ) {
        self.normalizedKey = normalizedKey
        self.title = title
        let plannedSet = Set(plannedDateKeys)
        self.plannedDateKeys = plannedSet.sorted()
        self.completedDateKeys = Set(completedDateKeys).intersection(plannedSet).sorted()
    }

    private enum CodingKeys: String, CodingKey {
        case normalizedKey
        case title
        case plannedDateKeys
        case completedDateKeys
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawTitle = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        let title = TaskTextSanitizer.sanitize(rawTitle, maxLength: TaskTextSanitizer.maxTaskTitleLength)
        let rawKey = (try? container.decodeIfPresent(String.self, forKey: .normalizedKey)) ?? ""
        let normalizedKey = rawKey.isEmpty ? TaskPredictionEngine.normalizeKey(title) : rawKey
        let planned = (try? container.decodeIfPresent([String].self, forKey: .plannedDateKeys)) ?? []
        let completed = (try? container.decodeIfPresent([String].self, forKey: .completedDateKeys)) ?? []
        self.init(
            normalizedKey: normalizedKey,
            title: title,
            plannedDateKeys: planned,
            completedDateKeys: completed
        )
    }
}

/// Single day cell inside the 52-week monochrome consistency heatmap.
public struct HeatmapCell: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { dateKey }
    public let dateKey: String
    public let date: Date
    public let completedCount: Int
    public let totalCount: Int
    public let ratio: Double
    /// Discrete intensity level in `0...4`.
    public let intensityLevel: Int
    public let isInSelectedPeriod: Bool
    public let isToday: Bool

    public init(
        dateKey: String,
        date: Date,
        completedCount: Int,
        totalCount: Int,
        ratio: Double,
        intensityLevel: Int,
        isInSelectedPeriod: Bool,
        isToday: Bool
    ) {
        self.dateKey = dateKey
        self.date = date
        self.completedCount = completedCount
        self.totalCount = totalCount
        self.ratio = ratio
        self.intensityLevel = min(max(intensityLevel, 0), 4)
        self.isInSelectedPeriod = isInSelectedPeriod
        self.isToday = isToday
    }
}

/// Auto-detected recurring task consistency summary (requires >= 2 distinct observed days).
public struct RecurringTaskSummary: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { normalizedKey }
    public let normalizedKey: String
    public let title: String
    public let completedDays: Int
    public let plannedDays: Int
    public let ratio: Double

    public init(
        normalizedKey: String,
        title: String,
        completedDays: Int,
        plannedDays: Int,
        ratio: Double
    ) {
        self.normalizedKey = normalizedKey
        self.title = title
        self.completedDays = completedDays
        self.plannedDays = plannedDays
        self.ratio = ratio
    }
}

/// Complete, honest, real-data snapshot rendered by `DashboardView`.
public struct DashboardSnapshot: Equatable, Sendable {
    public let timeframe: DashboardTimeframe
    public let dateRangeLabel: String
    public let periodDaysLabel: String
    public let completedCount: Int
    public let incompleteCount: Int
    public let totalCount: Int
    public let completionRatio: Double
    public let thisDayCompleted: Int
    public let twentyFourHourRescues: Int
    public let progressionsFinished: Int
    public let progressionStepsChecked: Int
    public let currentStreak: Int
    public let longestStreak: Int
    public let activeDaysInPeriod: Int
    public let totalDaysInPeriod: Int
    public let heatmapCells: [HeatmapCell]
    public let recurringTasks: [RecurringTaskSummary]

    public init(
        timeframe: DashboardTimeframe,
        dateRangeLabel: String,
        periodDaysLabel: String,
        completedCount: Int,
        incompleteCount: Int,
        totalCount: Int,
        completionRatio: Double,
        thisDayCompleted: Int,
        twentyFourHourRescues: Int,
        progressionsFinished: Int,
        progressionStepsChecked: Int,
        currentStreak: Int,
        longestStreak: Int,
        activeDaysInPeriod: Int,
        totalDaysInPeriod: Int,
        heatmapCells: [HeatmapCell],
        recurringTasks: [RecurringTaskSummary]
    ) {
        self.timeframe = timeframe
        self.dateRangeLabel = dateRangeLabel
        self.periodDaysLabel = periodDaysLabel
        self.completedCount = completedCount
        self.incompleteCount = incompleteCount
        self.totalCount = totalCount
        self.completionRatio = completionRatio
        self.thisDayCompleted = thisDayCompleted
        self.twentyFourHourRescues = twentyFourHourRescues
        self.progressionsFinished = progressionsFinished
        self.progressionStepsChecked = progressionStepsChecked
        self.currentStreak = currentStreak
        self.longestStreak = longestStreak
        self.activeDaysInPeriod = activeDaysInPeriod
        self.totalDaysInPeriod = totalDaysInPeriod
        self.heatmapCells = heatmapCells
        self.recurringTasks = recurringTasks
    }
}
