import Foundation

/// Core task entity supporting standard tasks and multi-step progression tasks.
public struct TaskItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var isCompleted: Bool
    public var completedAt: Date?
    public var createdAt: Date
    public var period: TaskPeriod
    public var isProgression: Bool
    public var steps: [ProgressionStep]
    public var sortOrder: Int
    public var archivedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        isCompleted: Bool = false,
        completedAt: Date? = nil,
        createdAt: Date = Date(),
        period: TaskPeriod = .thisDay,
        isProgression: Bool = false,
        steps: [ProgressionStep] = [],
        sortOrder: Int = 0,
        archivedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.completedAt = completedAt
        self.createdAt = createdAt
        self.period = period.normalized
        self.isProgression = isProgression
        self.steps = steps
        self.sortOrder = sortOrder
        self.archivedAt = archivedAt
    }

    /// Exact expiration date according to `period` and `createdAt`.
    public func expirationDate(calendar: Calendar = .current) -> Date {
        period.deadline(from: createdAt, calendar: calendar)
    }

    /// Whether the task has reached or passed its expiration date.
    public func isExpired(at now: Date = Date(), calendar: Calendar = .current) -> Bool {
        now >= expirationDate(calendar: calendar)
    }

    /// Remaining seconds until expiration, clamped to `>= 0`.
    public func remainingTime(at now: Date = Date(), calendar: Calendar = .current) -> TimeInterval {
        period.remainingInterval(now: now, createdAt: createdAt, calendar: calendar)
    }

    /// Human-readable remaining time string.
    public func remainingDescription(at now: Date = Date(), calendar: Calendar = .current) -> String {
        period.remainingDescription(now: now, createdAt: createdAt, calendar: calendar)
    }

    /// Number of completed steps in this progression task.
    public var completedStepCount: Int {
        steps.reduce(0) { $0 + ($1.isCompleted ? 1 : 0) }
    }

    /// Completion fraction in `0.0 ... 1.0`.
    /// For progression tasks with steps, reflects `completedStepCount / steps.count`.
    /// For standard tasks (or progression tasks with 0 steps), reflects `isCompleted`.
    public var progressionFraction: Double {
        if isProgression && !steps.isEmpty {
            return Double(completedStepCount) / Double(steps.count)
        }
        return isCompleted ? 1.0 : 0.0
    }

    /// The first incomplete step in a progression task, if any.
    public var currentActiveStep: ProgressionStep? {
        guard isProgression else { return nil }
        return steps.first { !$0.isCompleted }
    }

    /// The next incomplete step after `currentActiveStep`, if any.
    public var nextStep: ProgressionStep? {
        guard isProgression,
              let activeIndex = steps.firstIndex(where: { !$0.isCompleted }) else {
            return nil
        }
        let remainder = steps.index(after: activeIndex)
        guard remainder < steps.endIndex else { return nil }
        return steps[remainder...].first { !$0.isCompleted }
    }

    /// Whether this task has been archived after expiration.
    public var isArchived: Bool {
        archivedAt != nil
    }
}
