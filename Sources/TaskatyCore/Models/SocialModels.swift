import Foundation

/// Connection transport mode for the minimal Balanced Wings social circle.
/// Everyone connects their own free Cloudflare account (no third-party hosts).
public enum SocialConnectionMode: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case disconnected
    case cloudflare
}

/// Live progress state for 1-click Cloudflare OAuth 2.0 (PKCE) setup + immediate revocation.
public enum CloudflareProvisionStep: String, Codable, Equatable, Sendable {
    case idle
    case authorizing
    case provisioning
    case revokingToken
    case connected
    case failed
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
    /// Optional verified peer avatar bytes (`<= 64 KB`, EXIF-stripped 256×256 JPEG/image).
    public var avatarData: Data?
    /// SHA-256 hex digest corresponding to `avatarData` (used for `ETag` / `If-None-Match`).
    public var avatarHash: String?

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
        friendReactionToMe: SocialEmojiReaction? = nil,
        avatarData: Data? = nil,
        avatarHash: String? = nil
    ) {
        let sanitizedCode = TaskTextSanitizer.sanitize(uCode, maxLength: 32).uppercased()
        let sanitizedName = TaskTextSanitizer.sanitize(displayName, maxLength: Self.maxDisplayNameLength)
        let safeTotal = max(0, totalToday)
        let safeCompleted = min(max(0, completedToday), safeTotal)
        let validatedAvatar = Self.sanitizeAvatar(data: avatarData, hash: avatarHash)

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
        self.avatarData = validatedAvatar.data
        self.avatarHash = validatedAvatar.hash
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
        case avatarData
        case avatarHash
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
            friendReactionToMe: try? container.decodeIfPresent(SocialEmojiReaction.self, forKey: .friendReactionToMe),
            avatarData: try? container.decodeIfPresent(Data.self, forKey: .avatarData),
            avatarHash: try? container.decodeIfPresent(String.self, forKey: .avatarHash)
        )
    }

    static func sanitizeAvatar(data: Data?, hash: String?) -> (data: Data?, hash: String?) {
        guard let data, !data.isEmpty, data.count <= PeerAvatarCodec.maxPlaintextBytes else {
            return (nil, nil)
        }
        let computed = PeerAvatarCodec.sha256Hex(data)
        if let hash, !hash.isEmpty, hash.lowercased() != computed {
            return (nil, nil)
        }
        return (data, computed)
    }
}

/// Incoming friend invitation displayed on profile-avatar hover (red circle dot indicator).
public struct PendingFriendInvite: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var uCode: String
    public var displayName: String
    public var requestedCadence: SocialReportCadence
    public var avatarData: Data?
    public var avatarHash: String?
    public var receivedAt: Date

    public init(
        id: UUID = UUID(),
        uCode: String,
        displayName: String,
        requestedCadence: SocialReportCadence = .weekly,
        avatarData: Data? = nil,
        avatarHash: String? = nil,
        receivedAt: Date = Date()
    ) {
        let sanitizedCode = TaskTextSanitizer.sanitize(uCode, maxLength: 32).uppercased()
        let sanitizedName = TaskTextSanitizer.sanitize(displayName, maxLength: SocialFriend.maxDisplayNameLength)
        let validatedAvatar = SocialFriend.sanitizeAvatar(data: avatarData, hash: avatarHash)

        self.id = id
        self.uCode = sanitizedCode
        self.displayName = sanitizedName.isEmpty ? sanitizedCode : sanitizedName
        self.requestedCadence = requestedCadence
        self.avatarData = validatedAvatar.data
        self.avatarHash = validatedAvatar.hash
        self.receivedAt = receivedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case uCode
        case displayName
        case requestedCadence
        case avatarData
        case avatarHash
        case receivedAt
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
                debugDescription: "Invalid pending invite uCode format."
            )
        }
        let rawName = (try? container.decodeIfPresent(String.self, forKey: .displayName)) ?? cleanedCode

        self.init(
            id: id,
            uCode: cleanedCode,
            displayName: rawName,
            requestedCadence: (try? container.decodeIfPresent(SocialReportCadence.self, forKey: .requestedCadence)) ?? .weekly,
            avatarData: try? container.decodeIfPresent(Data.self, forKey: .avatarData),
            avatarHash: try? container.decodeIfPresent(String.self, forKey: .avatarHash),
            receivedAt: (try? container.decodeIfPresent(Date.self, forKey: .receivedAt)) ?? Date()
        )
    }
}

/// Sync status for the user's own D1 `profile_avatars` encrypted thumbnail.
public enum ProfileAvatarSyncState: String, Codable, Equatable, Hashable, Sendable {
    case localOnly
    case syncing
    case synced
    case failed
}

/// Unified slot rendered in the Balanced Wings row (accepted friends + pending invites together).
public enum SocialWingSlot: Identifiable, Equatable, Sendable {
    case friend(SocialFriend)
    case pendingInvite(PendingFriendInvite)

    public var id: String {
        switch self {
        case .friend(let f): return "friend-\(f.id.uuidString)"
        case .pendingInvite(let i): return "invite-\(i.id.uuidString)"
        }
    }

    public var displayName: String {
        switch self {
        case .friend(let f): return f.displayName
        case .pendingInvite(let i): return i.displayName
        }
    }

    public var uCode: String {
        switch self {
        case .friend(let f): return f.uCode
        case .pendingInvite(let i): return i.uCode
        }
    }

    public var avatarData: Data? {
        switch self {
        case .friend(let f): return f.avatarData
        case .pendingInvite(let i): return i.avatarData
        }
    }

    public var avatarHash: String? {
        switch self {
        case .friend(let f): return f.avatarHash
        case .pendingInvite(let i): return i.avatarHash
        }
    }

    public var isPending: Bool {
        if case .pendingInvite = self { return true }
        return false
    }
}

/// Persisted state for the minimal Balanced Wings social circle and connection preference.
public struct SocialCircleState: Codable, Equatable, Hashable, Sendable {
    public static let maxFriends: Int = 12
    public static let maxPendingInvites: Int = 20
    public static let maxConnectedHubHostLength: Int = 128

    public var connectionMode: SocialConnectionMode
    public var connectedHubHost: String?
    public var friends: [SocialFriend]
    public var pendingInvites: [PendingFriendInvite]
    /// User's own EXIF-stripped 256×256 JPEG peer thumbnail (`<= 64 KB`) ready for D1 `profile_avatars`.
    public var shareableProfileAvatarData: Data?
    public var shareableProfileAvatarHash: String?
    /// D1 `profile_avatars` sync metadata (backwards-compatible optional fields).
    public var profileAvatarETag: String?
    public var profileAvatarSyncedAt: Date?
    public var profileAvatarSyncState: ProfileAvatarSyncState
    /// 32-byte AES-256-GCM symmetric key protecting the user's current encrypted D1 avatar BLOB.
    public var shareableProfileAvatarKeyData: Data?

    public init(
        connectionMode: SocialConnectionMode = .disconnected,
        connectedHubHost: String? = nil,
        friends: [SocialFriend] = [],
        pendingInvites: [PendingFriendInvite] = [],
        shareableProfileAvatarData: Data? = nil,
        shareableProfileAvatarHash: String? = nil,
        profileAvatarETag: String? = nil,
        profileAvatarSyncedAt: Date? = nil,
        profileAvatarSyncState: ProfileAvatarSyncState = .localOnly,
        shareableProfileAvatarKeyData: Data? = nil
    ) {
        let dedupedFriends = Self.deduplicateAndCap(friends)
        let friendCodes = Set(dedupedFriends.map { $0.uCode.uppercased() })
        let validatedShareable = SocialFriend.sanitizeAvatar(
            data: shareableProfileAvatarData,
            hash: shareableProfileAvatarHash
        )
        let validatedKey = shareableProfileAvatarKeyData.flatMap { $0.count == 32 ? $0 : nil }

        self.connectionMode = connectionMode
        self.connectedHubHost = Self.sanitizeHubHost(connectedHubHost)
        self.friends = dedupedFriends
        self.pendingInvites = Self.deduplicateAndCapInvites(pendingInvites, excludingCodes: friendCodes)
        self.shareableProfileAvatarData = validatedShareable.data
        self.shareableProfileAvatarHash = validatedShareable.hash
        self.profileAvatarETag = profileAvatarETag.flatMap { $0.isEmpty ? nil : $0 }
        self.profileAvatarSyncedAt = profileAvatarSyncedAt
        self.profileAvatarSyncState = profileAvatarSyncState
        self.shareableProfileAvatarKeyData = validatedKey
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
        case pendingInvites
        case shareableProfileAvatarData
        case shareableProfileAvatarHash
        case profileAvatarETag
        case profileAvatarSyncedAt
        case profileAvatarSyncState
        case shareableProfileAvatarKeyData
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let mode = (try? container.decodeIfPresent(SocialConnectionMode.self, forKey: .connectionMode)) ?? .disconnected
        let host = try? container.decodeIfPresent(String.self, forKey: .connectedHubHost)
        let decodedFriends: [SocialFriend] = decodeLossyArray(from: container, forKey: .friends)
        let decodedInvites: [PendingFriendInvite] = decodeLossyArray(from: container, forKey: .pendingInvites)
        let rawShareData = try? container.decodeIfPresent(Data.self, forKey: .shareableProfileAvatarData)
        let rawShareHash = try? container.decodeIfPresent(String.self, forKey: .shareableProfileAvatarHash)
        let rawETag = try? container.decodeIfPresent(String.self, forKey: .profileAvatarETag)
        let rawSyncedAt = try? container.decodeIfPresent(Date.self, forKey: .profileAvatarSyncedAt)
        let rawSyncState = (try? container.decodeIfPresent(ProfileAvatarSyncState.self, forKey: .profileAvatarSyncState)) ?? .localOnly
        let rawKeyData = try? container.decodeIfPresent(Data.self, forKey: .shareableProfileAvatarKeyData)

        let dedupedFriends = Self.deduplicateAndCap(decodedFriends)
        let friendCodes = Set(dedupedFriends.map { $0.uCode.uppercased() })
        let validatedShareable = SocialFriend.sanitizeAvatar(data: rawShareData, hash: rawShareHash)
        let validatedKey = rawKeyData.flatMap { $0.count == 32 ? $0 : nil }

        self.connectionMode = mode
        self.connectedHubHost = mode == .disconnected ? nil : Self.sanitizeHubHost(host)
        self.friends = dedupedFriends
        self.pendingInvites = Self.deduplicateAndCapInvites(decodedInvites, excludingCodes: friendCodes)
        self.shareableProfileAvatarData = validatedShareable.data
        self.shareableProfileAvatarHash = validatedShareable.hash
        self.profileAvatarETag = rawETag.flatMap { $0.isEmpty ? nil : $0 }
        self.profileAvatarSyncedAt = rawSyncedAt
        self.profileAvatarSyncState = rawSyncState
        self.shareableProfileAvatarKeyData = validatedKey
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

    private static func deduplicateAndCapInvites(
        _ items: [PendingFriendInvite],
        excludingCodes: Set<String>
    ) -> [PendingFriendInvite] {
        var seenCodes = excludingCodes
        var seenIDs = Set<UUID>()
        var result: [PendingFriendInvite] = []
        result.reserveCapacity(min(items.count, maxPendingInvites))

        for item in items {
            let code = item.uCode.uppercased()
            guard !code.isEmpty,
                  seenCodes.insert(code).inserted,
                  seenIDs.insert(item.id).inserted else {
                continue
            }
            result.append(item)
            if result.count >= maxPendingInvites {
                break
            }
        }
        return result
    }
}
