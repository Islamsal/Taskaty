import Foundation

/// Active ambient focus countdown session tied to a single task.
public struct ActiveFocusSession: Equatable, Sendable {
    public let taskId: UUID
    public let taskTitle: String
    public let durationSeconds: TimeInterval
    public var remainingSeconds: TimeInterval
    public var isPaused: Bool
    public let startedAt: Date

    public init(
        taskId: UUID,
        taskTitle: String,
        durationSeconds: TimeInterval = 25 * 60,
        remainingSeconds: TimeInterval? = nil,
        isPaused: Bool = false,
        startedAt: Date = Date()
    ) {
        let safeDuration = max(durationSeconds, 1)
        let safeRemaining = min(max(remainingSeconds ?? safeDuration, 0), safeDuration)
        self.taskId = taskId
        self.taskTitle = taskTitle
        self.durationSeconds = safeDuration
        self.remainingSeconds = safeRemaining
        self.isPaused = isPaused
        self.startedAt = startedAt
    }

    /// Completion fraction (`0.0 ... 1.0`) of the focus session.
    public var progress: Double {
        let ratio = 1.0 - (remainingSeconds / max(durationSeconds, 1))
        return min(max(ratio, 0.0), 1.0)
    }

    /// Remaining time formatted as `MM:SS` (e.g. `"24:59"`).
    public var formattedRemaining: String {
        let total = max(0, Int(ceil(remainingSeconds)))
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
