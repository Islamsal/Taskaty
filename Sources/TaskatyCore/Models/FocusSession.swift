import Foundation

/// Active ambient focus countdown session tied to a single task.
public struct ActiveFocusSession: Equatable, Sendable {
    public let taskId: UUID
    public let taskTitle: String
    public let durationSeconds: TimeInterval
    public var remainingSeconds: TimeInterval
    public var isPaused: Bool
    public let startedAt: Date
    /// Wall-clock deadline while unpaused so sleep/wake and rapid pause/resume never freeze or drift.
    public var targetEndDate: Date?

    public init(
        taskId: UUID,
        taskTitle: String,
        durationSeconds: TimeInterval = 25 * 60,
        remainingSeconds: TimeInterval? = nil,
        isPaused: Bool = false,
        startedAt: Date = Date(),
        targetEndDate: Date? = nil
    ) {
        let safeDuration = (durationSeconds.isFinite && durationSeconds > 0)
            ? max(durationSeconds, 1)
            : 25 * 60
        let rawRemaining = remainingSeconds ?? safeDuration
        let finiteRemaining = rawRemaining.isFinite ? rawRemaining : safeDuration
        let safeRemaining = min(max(finiteRemaining, 0), safeDuration)

        self.taskId = taskId
        self.taskTitle = taskTitle
        self.durationSeconds = safeDuration
        self.remainingSeconds = safeRemaining
        self.isPaused = isPaused
        self.startedAt = startedAt
        if isPaused {
            self.targetEndDate = nil
        } else {
            self.targetEndDate = targetEndDate ?? startedAt.addingTimeInterval(safeRemaining)
        }
    }

    /// Completion fraction (`0.0 ... 1.0`) of the focus session.
    public var progress: Double {
        guard durationSeconds.isFinite, durationSeconds > 0, remainingSeconds.isFinite else {
            return 0.0
        }
        let ratio = 1.0 - (remainingSeconds / durationSeconds)
        return min(max(ratio, 0.0), 1.0)
    }

    /// Remaining time formatted as `MM:SS` (e.g. `"24:59"`).
    public var formattedRemaining: String {
        guard remainingSeconds.isFinite, remainingSeconds > 0 else {
            return "00:00"
        }
        let capped = min(remainingSeconds, Double(Int.max / 4))
        let total = max(0, Int(ceil(capped)))
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// Reconciles `remainingSeconds` against wall-clock `now` when running.
    @discardableResult
    public mutating func syncRemaining(at now: Date) -> TimeInterval {
        guard !isPaused, let endDate = targetEndDate else {
            return remainingSeconds
        }
        let raw = endDate.timeIntervalSince(now)
        let clamped = raw.isFinite ? min(max(raw, 0), durationSeconds) : 0
        remainingSeconds = clamped
        return clamped
    }
}
