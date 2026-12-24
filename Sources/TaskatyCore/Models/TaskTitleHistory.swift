import Foundation

/// A learned task title entry retained across midnight resets so Taskaty can predict
/// recurring tasks on future days purely on-device.
public struct TaskTitleHistoryEntry: Codable, Equatable, Hashable, Sendable {
    /// Lowercased, whitespace-collapsed/trimmed lookup key.
    public var normalizedKey: String
    /// Most recent exact casing entered by the user.
    public var title: String
    /// Number of times the user has created this task.
    public var useCount: Int
    public var firstUsedAt: Date
    public var lastUsedAt: Date

    public init(
        normalizedKey: String,
        title: String,
        useCount: Int = 1,
        firstUsedAt: Date = Date(),
        lastUsedAt: Date = Date()
    ) {
        self.normalizedKey = normalizedKey
        self.title = title
        self.useCount = max(1, useCount)
        self.firstUsedAt = firstUsedAt
        self.lastUsedAt = lastUsedAt
    }
}

/// Inline ghost-text autocomplete prediction returned for the user's current draft prefix.
public struct TaskTitlePrediction: Equatable, Hashable, Sendable {
    /// Exact typed prefix plus learned suffix (aligned right behind the user's cursor).
    public let fullTitle: String
    /// The prefix as typed by the user (leading whitespace stripped, trailing spaces preserved).
    public let typedPrefix: String
    /// Remaining predicted suffix to render as a faint shadow after the cursor.
    public let ghostSuffix: String
    /// Learned canonical title with the user's preferred casing to insert when pressing Tab.
    public let canonicalTitle: String

    public init(
        fullTitle: String,
        typedPrefix: String,
        ghostSuffix: String,
        canonicalTitle: String
    ) {
        self.fullTitle = fullTitle
        self.typedPrefix = typedPrefix
        self.ghostSuffix = ghostSuffix
        self.canonicalTitle = canonicalTitle
    }
}
