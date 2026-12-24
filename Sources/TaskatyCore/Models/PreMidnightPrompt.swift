import Foundation

/// Pending prompt shown when a `.thisDay` task is created within the pre-midnight window
/// (default: <= 3 hours before local 12:00 AM), offering a one-tap switch to `.twentyFourHours`.
public struct PreMidnightPrompt: Identifiable, Equatable, Sendable {
    public var id: UUID { taskId }
    public let taskId: UUID
    public let taskTitle: String
    public let timeUntilMidnight: TimeInterval
    public let formattedRemaining: String
    public let createdAt: Date

    public init(
        taskId: UUID,
        taskTitle: String,
        timeUntilMidnight: TimeInterval,
        formattedRemaining: String? = nil,
        createdAt: Date = Date()
    ) {
        self.taskId = taskId
        self.taskTitle = taskTitle
        self.timeUntilMidnight = max(0, timeUntilMidnight)
        self.formattedRemaining = formattedRemaining ?? TaskPeriod.formatDuration(timeUntilMidnight)
        self.createdAt = createdAt
    }
}
