import Foundation

/// Connection transport mode for the minimal Balanced Wings social circle.
public enum SocialConnectionMode: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case disconnected
    case cloudflare
    case friendHub
    case privateKey
}

/// Curated 6-emoji reaction set for strictly private 1:1 friend reactions.
public enum SocialEmojiReaction: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case fire = "🔥"
    case clap = "👏"
    case muscle = "💪"
    case heart = "❤️"
    case party = "🎉"
    case coffee = "☕"

    public var id: String { rawValue }
    public var emoji: String { rawValue }
}

/// Lightweight 1-tap nudge kinds sent between connected friends.
public enum SocialNudgeKind: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case whatsOnToday
    case rootingForYou
    case quickCheckIn

    public var id: String { rawValue }

    public var defaultLabel: String {
        switch self {
        case .whatsOnToday: return "What's on today?"
        case .rootingForYou: return "Rooting for you"
        case .quickCheckIn: return "Quick check-in"
        }
    }
}

/// Optional cadence for automatic friend progress snapshots.
public enum SocialReportCadence: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case none
    case daily
    case weekly
    case monthly
}

/// Errors returned when validating and adding a friend by `uCode`.
public enum SocialAddError: Error, Equatable, Sendable {
    case invalidCode
    case selfInvite
    case duplicate
    case circleFull
}

/// Privacy-scoped outbound reaction payload bound strictly to a single friend pair.
/// Structurally guarantees reactions from any other friend can never leak across peers.
public struct ScopedFriendReactionPayload: Equatable, Sendable {
    public let friendId: UUID
    public let recipientVisibleReaction: SocialEmojiReaction?

    public init(friendId: UUID, recipientVisibleReaction: SocialEmojiReaction?) {
        self.friendId = friendId
        self.recipientVisibleReaction = recipientVisibleReaction
    }
}

/// A friend entry in the user's minimal Balanced Wings social circle.
/// Reactions (`myReactionToFriend` and `friendReactionToMe`) are strictly isolated 1:1 per pair.
public struct SocialFriend: Identifiable, Codable, Equatable, Hashable, Sendable {
    public static let maxDisplayNameLength: Int = 40

    public let id: UUID
    public var uCode: String
    public var displayName: String
    public var completedToday: Int
    public var totalToday: Int
    public var reportCadence: SocialReportCadence
    public var includeTaskTitles: Bool
    public var lastSnapshotSentAt: Date?
    public var lastNudgeSent: SocialNudgeKind?
    public var lastNudgeSentAt: Date?
    /// Strictly private 1:1 reaction sent by YOU to this friend.
    public var myReactionToFriend: SocialEmojiReaction?
    /// Strictly private 1:1 reaction sent by THIS friend to YOU (never shared with other friends).
    public var friendReactionToMe: SocialEmojiReaction?

    public init(
        id: UUID = UUID(),
        uCode: String,
        displayName: String,
        completedToday: Int = 0,
        totalToday: Int = 0,
        reportCadence: SocialReportCadence = .none,
        includeTaskTitles: Bool = false,
        lastSnapshotSentAt: Date? = nil,
        lastNudgeSent: SocialNudgeKind? = nil,
        lastNudgeSentAt: Date? = nil,
        myReactionToFriend: SocialEmojiReaction? = nil,
        friendReactionToMe: SocialEmojiReaction? = nil
    ) {
        let sanitizedCode = TaskTextSanitizer.sanitize(uCode, maxLength: 32).uppercased()
        let sanitizedName = TaskTextSanitizer.sanitize(displayName, maxLength: Self.maxDisplayNameLength)
        let safeTotal = max(0, totalToday)
        let safeCompleted = min(max(0, completedToday), safeTotal)

        self.id = id
        self.uCode = sanitizedCode
        self.displayName = sanitizedName.isEmpty ? sanitizedCode : sanitizedName
        self.completedToday = safeCompleted
        self.totalToday = safeTotal
        self.reportCadence = reportCadence
        self.includeTaskTitles = includeTaskTitles
        self.lastSnapshotSentAt = lastSnapshotSentAt
        self.lastNudgeSent = lastNudgeSent
        self.lastNudgeSentAt = lastNudgeSentAt
        self.myReactionToFriend = myReactionToFriend
        self.friendReactionToMe = friendReactionToMe
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case uCode
        case displayName
        case completedToday
        case totalToday
        case reportCadence
        case includeTaskTitles
        case lastSnapshotSentAt
        case lastNudgeSent
        case lastNudgeSentAt
        case myReactionToFriend
        case friendReactionToMe
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(UUID.self, forKey: .id)
        let rawCode = try container.decode(String.self, forKey: .uCode)
        let cleanedCode = TaskTextSanitizer.sanitize(rawCode, maxLength: 32).uppercased()
        guard TaskTextSanitizer.isStrictICode(cleanedCode) else {
            throw DecodingError.dataCorruptedError(
                forKey: .uCode,
                in: container,
                debugDescription: "Invalid friend uCode format."
            )
        }
        let rawName = (try? container.decodeIfPresent(String.self, forKey: .displayName)) ?? cleanedCode
        let total = max(0, (try? container.decodeIfPresent(Int.self, forKey: .totalToday)) ?? 0)
        let completed = min(max(0, (try? container.decodeIfPresent(Int.self, forKey: .completedToday)) ?? 0), total)

        self.init(
            id: id,
            uCode: cleanedCode,
            displayName: rawName,
            completedToday: completed,
            totalToday: total,
            reportCadence: (try? container.decodeIfPresent(SocialReportCadence.self, forKey: .reportCadence)) ?? .none,
            includeTaskTitles: (try? container.decodeIfPresent(Bool.self, forKey: .includeTaskTitles)) ?? false,
            lastSnapshotSentAt: try? container.decodeIfPresent(Date.self, forKey: .lastSnapshotSentAt),
            lastNudgeSent: try? container.decodeIfPresent(SocialNudgeKind.self, forKey: .lastNudgeSent),
            lastNudgeSentAt: try? container.decodeIfPresent(Date.self, forKey: .lastNudgeSentAt),
            myReactionToFriend: try? container.decodeIfPresent(SocialEmojiReaction.self, forKey: .myReactionToFriend),
            friendReactionToMe: try? container.decodeIfPresent(SocialEmojiReaction.self, forKey: .friendReactionToMe)
        )
    }
}

/// Persisted state for the minimal Balanced Wings social circle and connection preference.
public struct SocialCircleState: Codable, Equatable, Hashable, Sendable {
    public static let maxFriends: Int = 12
    public static let maxConnectedHubHostLength: Int = 128

    public var connectionMode: SocialConnectionMode
    public var connectedHubHost: String?
    public var friends: [SocialFriend]

    public init(
        connectionMode: SocialConnectionMode = .disconnected,
        connectedHubHost: String? = nil,
        friends: [SocialFriend] = []
    ) {
        self.connectionMode = connectionMode
        self.connectedHubHost = Self.sanitizeHubHost(connectedHubHost)
        self.friends = Self.deduplicateAndCap(friends)
    }

    /// Returns ONLY the reaction visible between you and the requested friend,
    /// structurally preventing any other friend's reaction from leaking.
    public func scopedReactionPayload(forFriendId friendId: UUID) -> ScopedFriendReactionPayload? {
        guard let friend = friends.first(where: { $0.id == friendId }) else {
            return nil
        }
        return ScopedFriendReactionPayload(
            friendId: friend.id,
            recipientVisibleReaction: friend.myReactionToFriend
        )
    }

    private enum CodingKeys: String, CodingKey {
        case connectionMode
        case connectedHubHost
        case friends
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let mode = (try? container.decodeIfPresent(SocialConnectionMode.self, forKey: .connectionMode)) ?? .disconnected
        let host = try? container.decodeIfPresent(String.self, forKey: .connectedHubHost)
        let decodedFriends: [SocialFriend] = decodeLossyArray(from: container, forKey: .friends)

        self.connectionMode = mode
        self.connectedHubHost = mode == .disconnected ? nil : Self.sanitizeHubHost(host)
        self.friends = Self.deduplicateAndCap(decodedFriends)
    }

    static func sanitizeHubHost(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = TaskTextSanitizer.sanitize(raw, maxLength: maxConnectedHubHostLength)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func deduplicateAndCap(_ items: [SocialFriend]) -> [SocialFriend] {
        var seenCodes = Set<String>()
        var seenIDs = Set<UUID>()
        var result: [SocialFriend] = []
        result.reserveCapacity(min(items.count, maxFriends))

        for item in items {
            let code = item.uCode.uppercased()
            guard !code.isEmpty,
                  seenCodes.insert(code).inserted,
                  seenIDs.insert(item.id).inserted else {
                continue
            }
            result.append(item)
            if result.count >= maxFriends {
                break
            }
        }
        return result
    }
}
