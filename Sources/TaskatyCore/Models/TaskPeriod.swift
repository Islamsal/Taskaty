import Foundation

/// Defines how long a task remains active before expiring and archiving.
public enum TaskPeriod: Codable, Equatable, Hashable, Sendable {
    /// Active immediately on creation; resets/expires at the next local 12:00 AM (00:00).
    case thisDay
    /// Active for exactly 24 hours from `createdAt`, surviving across local midnight.
    case twentyFourHours
    /// Active for a user-specified number of hours (clamped to `1...168`) from `createdAt`.
    case customHours(Int)

    /// Valid inclusive range for `.customHours`.
    public static let validCustomHoursRange: ClosedRange<Int> = 1...168

    /// Returns a normalized period with `.customHours` clamped to `1...168`.
    public var normalized: TaskPeriod {
        switch self {
        case .thisDay:
            return .thisDay
        case .twentyFourHours:
            return .twentyFourHours
        case .customHours(let hours):
            let clamped = min(max(hours, Self.validCustomHoursRange.lowerBound), Self.validCustomHoursRange.upperBound)
            return .customHours(clamped)
        }
    }

    /// Computes the exact expiration timestamp for a task created at `createdAt`.
    public func deadline(from createdAt: Date, calendar: Calendar = .current) -> Date {
        switch self.normalized {
        case .thisDay:
            return DayProgressCalculator.nextMidnight(after: createdAt, calendar: calendar)
        case .twentyFourHours:
            return createdAt.addingTimeInterval(24 * 3600)
        case .customHours(let hours):
            return createdAt.addingTimeInterval(TimeInterval(hours) * 3600)
        }
    }

    /// Human-readable full label for menus and inspectors.
    public var displayLabel: String {
        switch self.normalized {
        case .thisDay:
            return "This Day"
        case .twentyFourHours:
            return "24 Hours"
        case .customHours(let hours):
            return hours == 1 ? "1 Hour" : "\(hours) Hours"
        }
    }

    /// Compact label for pills, badges, and Dynamic Island surfaces.
    public var shortLabel: String {
        switch self.normalized {
        case .thisDay:
            return "Today"
        case .twentyFourHours:
            return "24h"
        case .customHours(let hours):
            return "\(hours)h"
        }
    }

    /// Recommended SF Symbol name for this period type.
    public var iconName: String {
        switch self.normalized {
        case .thisDay:
            return "sun.max"
        case .twentyFourHours:
            return "clock.arrow.circlepath"
        case .customHours:
            return "timer"
        }
    }

    /// Remaining seconds until expiration, clamped to `>= 0`.
    public func remainingInterval(
        now: Date = Date(),
        createdAt: Date,
        calendar: Calendar = .current
    ) -> TimeInterval {
        max(0, deadline(from: createdAt, calendar: calendar).timeIntervalSince(now))
    }

    /// Human-readable remaining duration description (e.g. `"2h 15m left"`, `"42m left"`, `"Expired"`).
    public func remainingDescription(
        now: Date = Date(),
        createdAt: Date,
        calendar: Calendar = .current
    ) -> String {
        let remaining = deadline(from: createdAt, calendar: calendar).timeIntervalSince(now)
        if remaining <= 0 {
            return "Expired"
        }
        return "\(Self.formatDuration(remaining)) left"
    }

    /// Formats a positive duration interval cleanly (e.g. `"2d 4h"`, `"2h 15m"`, `"42m"`, `"< 1m"`).
    public static func formatDuration(_ interval: TimeInterval) -> String {
        let clamped = max(0, interval)
        if clamped < 60 {
            return "< 1m"
        }

        let totalMinutes = Int(floor(clamped / 60))
        let totalHours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if totalHours >= 48 {
            let days = totalHours / 24
            let hours = totalHours % 24
            return hours == 0 ? "\(days)d" : "\(days)d \(hours)h"
        }

        if totalHours > 0 {
            return minutes == 0 ? "\(totalHours)h" : "\(totalHours)h \(minutes)m"
        }

        return "\(minutes)m"
    }
}
