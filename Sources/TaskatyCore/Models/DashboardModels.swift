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
        self.completedCount = max(0, completedCount)
        self.totalCount = max(0, totalCount)
        self.thisDayCompleted = max(0, thisDayCompleted)
        self.twentyFourHourRescues = max(0, twentyFourHourRescues)
        self.progressionsFinished = max(0, progressionsFinished)
        self.progressionStepsChecked = max(0, progressionStepsChecked)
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
        self.plannedDateKeys = Array(Set(plannedDateKeys)).sorted()
        self.completedDateKeys = Array(Set(completedDateKeys)).sorted()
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
