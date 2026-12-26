import CryptoKit
import Foundation
import Observation
#if canImport(AppKit)
import AppKit
#endif

/// Single source of truth for tasks, progression steps, midnight expiration, day progress,
/// and user preferences — shared across Main Window, Dynamic Island, and Menu Bar.
@MainActor
@Observable
public final class TaskStore {
    // MARK: - Observable State

    /// Active, non-archived tasks ordered by `sortOrder`.
    public private(set) var tasks: [TaskItem]

    /// Recently expired/reset tasks (retained for 7 days, newest first).
    public private(set) var archivedTasks: [TaskItem]

    /// Persistent application preferences.
    public private(set) var settings: AppSettings

    /// Learned task title history retained across midnight resets for local predictive input.
    public private(set) var titleHistory: [TaskTitleHistoryEntry]

    /// Permanently committed daily task completion records (retained up to 400 days).
    public private(set) var dailyRecords: [String: DailyCompletionRecord]

    /// Permanently committed recurring title occurrence records (retained up to 400 days).
    public private(set) var recurringRecords: [String: RecurringTitleRecord]

    /// Minimal Balanced Wings social circle and connection state (strict 1:1 reaction isolation).
    public private(set) var socialState: SocialCircleState

    /// Pending alert when a `.thisDay` task is created within the pre-midnight window.
    public var activePreMidnightPrompt: PreMidnightPrompt?

    /// Exact fraction (`0.0 ... 1.0`) of the current local day elapsed (`00:00` to `24:00`).
    public private(set) var dayProgress: Double

    /// Timestamp of the last expiration sweep.
    public private(set) var lastSweepDate: Date

    /// Number of tasks archived during the most recent non-empty expiration sweep.
    public private(set) var lastMidnightResetCount: Int = 0

    /// Currently active ambient focus timer session, if any.
    public private(set) var activeFocusSession: ActiveFocusSession? = nil

    /// Most recent persistence save error description, if any (cleared on next successful save).
    public private(set) var lastSaveError: String? = nil

    /// Live progress state for 1-click Cloudflare OAuth 2.0 (PKCE) provisioning.
    public private(set) var cloudflareProvisionStep: CloudflareProvisionStep = .idle

    /// Confirms whether the ephemeral Cloudflare OAuth token was immediately revoked after provisioning.
    public private(set) var lastCloudflareTokenRevoked: Bool = false

    // MARK: - Callbacks

    /// Invoked immediately when a new `.thisDay` task triggers the pre-midnight alert window.
    @ObservationIgnored
    public var onPreMidnightPrompt: ((PreMidnightPrompt) -> Void)?

    /// Invoked whenever one or more tasks expire and move to `archivedTasks`.
    @ObservationIgnored
    public var onTasksExpired: (([TaskItem]) -> Void)?

    // MARK: - Dependencies & Lifecycle

    @ObservationIgnored
    private let persistence: PersistenceManager

    @ObservationIgnored
    private let avatarStorage: AvatarStorageManager

    @ObservationIgnored
    private let peerAvatarCache: PeerAvatarCache

    @ObservationIgnored
    private let cloudflareAvatarClient: CloudflareAvatarClient

    @ObservationIgnored
    private let cloudflareOAuthProvisioner: CloudflareOAuthProvisioner

    @ObservationIgnored
    private var localSigningKey: Curve25519.Signing.PrivateKey?

    @ObservationIgnored
    private let calendarProvider: @Sendable () -> Calendar

    private var calendar: Calendar {
        calendarProvider()
    }

    @ObservationIgnored
    private let nowProvider: @Sendable () -> Date

    @ObservationIgnored
    private let timersEnabled: Bool

    @ObservationIgnored
    private var isSeedingDemoTasks: Bool = false

    @ObservationIgnored
    nonisolated(unsafe) private var periodicTimer: Timer?

    @ObservationIgnored
    nonisolated(unsafe) private var midnightTimer: Timer?

    @ObservationIgnored
    nonisolated(unsafe) private var focusTimer: Timer?

    @ObservationIgnored
    nonisolated(unsafe) private var defaultNotificationTokens: [NSObjectProtocol] = []

    @ObservationIgnored
    nonisolated(unsafe) private var workspaceNotificationTokens: [NSObjectProtocol] = []

    // MARK: - Init / Deinit

    public init(
        persistence: PersistenceManager = PersistenceManager(),
        avatarStorage: AvatarStorageManager? = nil,
        peerAvatarCache: PeerAvatarCache? = nil,
        cloudflareAvatarClient: CloudflareAvatarClient = CloudflareAvatarClient(),
        cloudflareOAuthProvisioner: CloudflareOAuthProvisioner = CloudflareOAuthProvisioner(),
        calendar: Calendar? = nil,
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        startTimers: Bool = true
    ) {
        self.persistence = persistence
        self.avatarStorage = avatarStorage ?? AvatarStorageManager(baseDirectoryURL: persistence.storageDirectoryURL)
        self.peerAvatarCache = peerAvatarCache ?? PeerAvatarCache(baseDirectoryURL: persistence.storageDirectoryURL)
        self.cloudflareAvatarClient = cloudflareAvatarClient
        self.cloudflareOAuthProvisioner = cloudflareOAuthProvisioner
        if let calendar {
            self.calendarProvider = { calendar }
        } else {
            self.calendarProvider = { Calendar.autoupdatingCurrent }
        }
        self.nowProvider = nowProvider
        self.timersEnabled = startTimers

        let loaded = persistence.load()
        let now = nowProvider()
        let activeCal = self.calendarProvider()
        // Deduplicate active task IDs defensively.
        var seenIDs = Set<UUID>()
        self.tasks = loaded.tasks
            .sorted { $0.sortOrder < $1.sortOrder }
            .filter { seenIDs.insert($0.id).inserted }
        // Deduplicate archived task IDs defensively and exclude any ID already in `tasks`.
        let prunedArchived = persistence.pruneOldArchivedTasks(
            loaded.archivedTasks,
            referenceDate: now,
            calendar: activeCal
        )
        var seenArchivedIDs = Set<UUID>()
        self.archivedTasks = prunedArchived.filter { item in
            !seenIDs.contains(item.id) && seenArchivedIDs.insert(item.id).inserted
        }
        self.settings = loaded.settings
        self.titleHistory = Self.capAndDeduplicateHistory(loaded.titleHistory)
        self.dailyRecords = loaded.dailyRecords
        self.recurringRecords = loaded.recurringRecords
        self.socialState = loaded.socialState
        self.dayProgress = DayProgressCalculator.dayProgress(for: now, calendar: activeCal)
        self.lastSweepDate = now

        // Reconcile any tasks that expired while the app was closed.
        _ = performExpirationSweep(now: now)

        if startTimers {
            startLifecycleMonitoring()
        }
    }

    deinit {
        let pTimer = periodicTimer
        let mTimer = midnightTimer
        let fTimer = focusTimer
        if Thread.isMainThread {
            pTimer?.invalidate()
            mTimer?.invalidate()
            fTimer?.invalidate()
        } else {
            let timers = [pTimer, mTimer, fTimer].compactMap { $0 }
            let box = UncheckedSendableTimers(timers)
            DispatchQueue.main.async {
                for timer in box.timers {
                    timer.invalidate()
                }
            }
        }
        for token in defaultNotificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        #if canImport(AppKit)
        for token in workspaceNotificationTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        #endif
    }

    // MARK: - Computed Helpers for UI

    /// All active tasks sorted by `sortOrder`.
    public var activeTasks: [TaskItem] {
        tasks
    }

    /// Active tasks not yet marked complete.
    public var incompleteTasks: [TaskItem] {
        tasks.filter { !$0.isCompleted }
    }

    /// Active tasks marked complete (still visible until expiration/reset).
    public var completedTasks: [TaskItem] {
        tasks.filter { $0.isCompleted }
    }

    /// Active progression tasks.
    public var progressionTasks: [TaskItem] {
        tasks.filter { $0.isProgression }
    }

    /// Active standard (non-progression) tasks.
    public var standardTasks: [TaskItem] {
        tasks.filter { !$0.isProgression }
    }

    public var totalTaskCount: Int {
        tasks.count
    }

    public var completedTaskCount: Int {
        tasks.reduce(0) { $0 + ($1.isCompleted ? 1 : 0) }
    }

    /// Fraction (`0.0 ... 1.0`) of active tasks currently completed.
    public var completionFraction: Double {
        guard !tasks.isEmpty else { return 0.0 }
        return Double(completedTaskCount) / Double(tasks.count)
    }

    /// First incomplete task (ideal for compact Dynamic Island display).
    public var primaryActiveTask: TaskItem? {
        tasks.first { !$0.isCompleted }
    }

    /// First incomplete progression task, falling back to the first progression task if all are done.
    public var activeProgressionTask: TaskItem? {
        tasks.first { $0.isProgression && !$0.isCompleted }
            ?? tasks.first { $0.isProgression }
    }

    /// Remaining seconds until the next local 12:00 AM.
    public var timeUntilMidnight: TimeInterval {
        DayProgressCalculator.timeUntilMidnight(from: nowProvider(), calendar: calendar)
    }

    /// Formatted string of remaining time until next local 12:00 AM (e.g. `"5h 12m"`).
    public var formattedTimeUntilMidnight: String {
        DayProgressCalculator.formattedTimeUntilMidnight(from: nowProvider(), calendar: calendar)
    }

    /// File URL of the user's original, unmodified profile avatar image, if configured and present on disk.
    public var profileAvatarURL: URL? {
        avatarStorage.avatarURL(for: settings.profileAvatar)
    }

    /// Trimmed display name, falling back to `AppSettings.defaultUserDisplayName` if empty.
    public var effectiveDisplayName: String {
        let trimmed = settings.userDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AppSettings.defaultUserDisplayName : trimmed
    }

    // MARK: - Balanced Wings Social Circle (Private 1:1 Reactions)

    /// Up to 4 friends split cleanly across the left and right wings of the centered user avatar:
    /// 0 -> 0L/0R, 1 -> 1L/0R, 2 -> 1L/1R, 3 -> 2L/1R, 4+ -> 2L/2R.
    public var balancedWingFriends: (left: [SocialFriend], right: [SocialFriend]) {
        let shown = Array(socialState.friends.prefix(4))
        let leftCount = (shown.count + 1) / 2
        return (
            left: Array(shown.prefix(leftCount)),
            right: Array(shown.dropFirst(leftCount))
        )
    }

    /// Unified Balanced Wings slots combining accepted friends (up to 4) AND pending invites (up to 2)
    /// so pending requested friends appear directly inside the wings and are never silently hidden.
    public var balancedWingSlots: (left: [SocialWingSlot], right: [SocialWingSlot]) {
        let visibleFriends = socialState.friends.prefix(4).map(SocialWingSlot.friend)
        let visiblePending = socialState.pendingInvites.prefix(2).map(SocialWingSlot.pendingInvite)

        var left: [SocialWingSlot] = []
        var right: [SocialWingSlot] = []

        for friendSlot in visibleFriends {
            if left.count <= right.count {
                left.append(friendSlot)
            } else {
                right.append(friendSlot)
            }
        }
        for pendingSlot in visiblePending {
            if right.count <= left.count {
                right.append(pendingSlot)
            } else {
                left.append(pendingSlot)
            }
        }
        return (left: left, right: right)
    }

    /// Updates the social connection transport mode and optional hub host, persisting immediately.
    public func setSocialConnectionMode(_ mode: SocialConnectionMode, hubHost: String? = nil) {
        socialState.connectionMode = mode
        socialState.connectedHubHost = mode == .disconnected ? nil : SocialCircleState.sanitizeHubHost(hubHost)
        saveState()
    }

    /// Strictly validates and adds a friend by `TSK-XXXX-XX` invite code (unambiguous alphabet).
    /// Rejects invalid formats, self-invites, duplicates, and additions beyond the 12-friend cap.
    @discardableResult
    public func addSocialFriend(
        uCode: String,
        displayName: String? = nil
    ) -> Result<SocialFriend, SocialAddError> {
        let cleanedCode = TaskTextSanitizer.sanitize(uCode, maxLength: 32).uppercased()
        guard TaskTextSanitizer.isStrictICode(cleanedCode) else {
            return .failure(.invalidCode)
        }
        guard cleanedCode != settings.userICode.uppercased() else {
            return .failure(.selfInvite)
        }
        guard !socialState.friends.contains(where: { $0.uCode.uppercased() == cleanedCode }) else {
            return .failure(.duplicate)
        }
        guard socialState.friends.count < SocialCircleState.maxFriends else {
            return .failure(.circleFull)
        }

        let cleanedName = displayName.map {
            TaskTextSanitizer.sanitize($0, maxLength: SocialFriend.maxDisplayNameLength)
        } ?? ""
        let friend = SocialFriend(
            uCode: cleanedCode,
            displayName: cleanedName.isEmpty ? cleanedCode : cleanedName
        )
        socialState.friends.append(friend)
        saveState()
        return .success(friend)
    }

    /// Removes a friend from the social circle by ID.
    public func removeSocialFriend(id: UUID) {
        guard let index = socialState.friends.firstIndex(where: { $0.id == id }) else { return }
        socialState.friends.remove(at: index)
        saveState()
    }

    /// Sets or toggles off YOUR strictly private 1:1 reaction to a specific friend.
    /// Never affects any other friend.
    public func setMyReaction(_ reaction: SocialEmojiReaction?, forFriendId friendId: UUID) {
        guard let index = socialState.friends.firstIndex(where: { $0.id == friendId }) else { return }
        if let reaction {
            socialState.friends[index].myReactionToFriend = (socialState.friends[index].myReactionToFriend == reaction) ? nil : reaction
        } else {
            socialState.friends[index].myReactionToFriend = nil
        }
        saveState()
    }

    /// Records an incoming strictly private 1:1 reaction from a specific friend.
    /// Never leaks to or mutates any other friend.
    public func recordIncomingReaction(_ reaction: SocialEmojiReaction?, fromFriendId friendId: UUID) {
        guard let index = socialState.friends.firstIndex(where: { $0.id == friendId }) else { return }
        socialState.friends[index].friendReactionToMe = reaction
        saveState()
    }

    /// Records a task progress snapshot sent to a specific friend.
    public func sendTaskSnapshot(toFriendId friendId: UUID) {
        guard let index = socialState.friends.firstIndex(where: { $0.id == friendId }) else { return }
        let now = nowProvider()
        socialState.friends[index].lastSnapshotSentAt = now
        saveState(now: now)
    }

    /// Sends a lightweight 1-tap nudge to a specific friend.
    public func sendNudge(_ nudge: SocialNudgeKind, toFriendId friendId: UUID) {
        guard let index = socialState.friends.firstIndex(where: { $0.id == friendId }) else { return }
        let now = nowProvider()
        socialState.friends[index].lastNudgeSent = nudge
        socialState.friends[index].lastNudgeSentAt = now
        saveState(now: now)
    }

    /// Updates automatic report cadence (and optionally task title sharing) for a specific friend.
    public func updateFriendReportCadence(
        _ cadence: SocialReportCadence,
        includeTaskTitles: Bool? = nil,
        forFriendId friendId: UUID
    ) {
        guard let index = socialState.friends.firstIndex(where: { $0.id == friendId }) else { return }
        socialState.friends[index].reportCadence = cadence
        if let includeTaskTitles {
            socialState.friends[index].includeTaskTitles = includeTaskTitles
        }
        saveState()
    }

    /// Rotates the user's own `TSK-XXXX-XX` invite code to a guaranteed-new code
    /// without disturbing existing friends in `socialState.friends`.
    @discardableResult
    public func rotateUserICode() -> String {
        let previous = settings.userICode.uppercased()
        var candidate = AppSettings.generateICode()
        var attempts = 0
        while candidate.uppercased() == previous && attempts < 16 {
            candidate = AppSettings.generateICode()
            attempts += 1
        }
        settings.userICode = candidate
        saveState()
        return candidate
    }

    // MARK: - Pending Friend Invitations & D1 Peer Avatars

    /// Records an incoming friend invitation displayed via the minimal red dot on profile hover.
    /// Rejects invalid `uCode`, self-invite, already-connected friend, duplicate pending invite,
    /// and additions past the 20-invite cap. Untrusted `avatarData` is defensively verified first.
    @discardableResult
    public func receivePendingInvite(
        uCode: String,
        displayName: String? = nil,
        requestedCadence: SocialReportCadence = .weekly,
        avatarData: Data? = nil
    ) -> Result<PendingFriendInvite, SocialAddError> {
        let cleanedCode = TaskTextSanitizer.sanitize(uCode, maxLength: 32).uppercased()
        guard TaskTextSanitizer.isStrictICode(cleanedCode) else {
            return .failure(.invalidCode)
        }
        guard cleanedCode != settings.userICode.uppercased() else {
            return .failure(.selfInvite)
        }
        guard !socialState.friends.contains(where: { $0.uCode.uppercased() == cleanedCode }) else {
            return .failure(.duplicate)
        }
        guard !socialState.pendingInvites.contains(where: { $0.uCode.uppercased() == cleanedCode }) else {
            return .failure(.duplicate)
        }
        guard socialState.pendingInvites.count < SocialCircleState.maxPendingInvites else {
            return .failure(.circleFull)
        }

        var verifiedData: Data?
        var verifiedHash: String?
        if let rawAvatar = avatarData,
           let decoded = try? PeerAvatarCodec.decodeVerifiedAvatar(from: rawAvatar) {
            verifiedData = rawAvatar
            verifiedHash = decoded.sha256Hex
        }

        let cleanedName = displayName.map {
            TaskTextSanitizer.sanitize($0, maxLength: SocialFriend.maxDisplayNameLength)
        } ?? ""
        let invite = PendingFriendInvite(
            uCode: cleanedCode,
            displayName: cleanedName.isEmpty ? cleanedCode : cleanedName,
            requestedCadence: requestedCadence,
            avatarData: verifiedData,
            avatarHash: verifiedHash,
            receivedAt: nowProvider()
        )
        socialState.pendingInvites.append(invite)
        saveState()
        return .success(invite)
    }

    /// Accepts a pending invitation, promoting the inviter (and verified avatar) directly into
    /// `socialState.friends` and removing the invite. Honors the 12-friend cap.
    @discardableResult
    public func acceptPendingInvite(
        id: UUID,
        cadence: SocialReportCadence? = nil
    ) -> Result<SocialFriend, SocialAddError> {
        guard let index = socialState.pendingInvites.firstIndex(where: { $0.id == id }) else {
            return .failure(.invalidCode)
        }
        let invite = socialState.pendingInvites[index]
        guard !socialState.friends.contains(where: { $0.uCode.uppercased() == invite.uCode.uppercased() }) else {
            socialState.pendingInvites.remove(at: index)
            saveState()
            return .failure(.duplicate)
        }
        guard socialState.friends.count < SocialCircleState.maxFriends else {
            return .failure(.circleFull)
        }

        let friend = SocialFriend(
            uCode: invite.uCode,
            displayName: invite.displayName,
            reportCadence: cadence ?? invite.requestedCadence,
            avatarData: invite.avatarData,
            avatarHash: invite.avatarHash
        )
        socialState.pendingInvites.remove(at: index)
        socialState.friends.append(friend)
        saveState()
        return .success(friend)
    }

    /// Declines and removes a pending invitation.
    public func declinePendingInvite(id: UUID) {
        guard let index = socialState.pendingInvites.firstIndex(where: { $0.id == id }) else { return }
        socialState.pendingInvites.remove(at: index)
        saveState()
    }

    /// Updates a connected friend's cached peer avatar after defensive verification.
    public func updateFriendAvatar(id: UUID, avatarData: Data?) {
        guard let index = socialState.friends.firstIndex(where: { $0.id == id }) else { return }
        if let rawData = avatarData {
            guard let decoded = try? PeerAvatarCodec.decodeVerifiedAvatar(from: rawData) else { return }
            socialState.friends[index].avatarData = rawData
            socialState.friends[index].avatarHash = decoded.sha256Hex
        } else {
            socialState.friends[index].avatarData = nil
            socialState.friends[index].avatarHash = nil
        }
        saveState()
    }

    /// Generates and stores the user's EXIF-stripped `256×256` JPEG peer thumbnail (`<= 64 KB`)
    /// ready for D1 `profile_avatars` E2EE upload and 0-RTT invite previews.
    @discardableResult
    public func updateShareableProfileAvatar(
        from sourceURL: URL,
        crop: ProfileAvatarConfig
    ) -> Result<EncodedPeerAvatar, PeerAvatarCodecError> {
        do {
            let encoded = try PeerAvatarCodec.encodePeerThumbnail(from: sourceURL, crop: crop)
            socialState.shareableProfileAvatarData = encoded.data
            socialState.shareableProfileAvatarHash = encoded.sha256Hex
            saveState()
            return .success(encoded)
        } catch let error as PeerAvatarCodecError {
            return .failure(error)
        } catch {
            return .failure(.unreadableSource)
        }
    }

    /// Clears the user's cached shareable peer profile thumbnail.
    public func clearShareableProfileAvatar() {
        guard socialState.shareableProfileAvatarData != nil
                || socialState.shareableProfileAvatarHash != nil
                || socialState.profileAvatarETag != nil
                || socialState.shareableProfileAvatarKeyData != nil else {
            return
        }
        socialState.shareableProfileAvatarData = nil
        socialState.shareableProfileAvatarHash = nil
        socialState.profileAvatarETag = nil
        socialState.profileAvatarSyncedAt = nil
        socialState.profileAvatarSyncState = .localOnly
        socialState.shareableProfileAvatarKeyData = nil
        saveState()
    }

    // MARK: - Cloudflare D1 Profile Avatar Sync

    /// Uploads the user's encrypted `256×256` JPEG peer thumbnail to their Cloudflare D1 hub (`PUT /profile/avatar`).
    @discardableResult
    public func syncOwnProfileAvatarToD1(
        signingKey: Curve25519.Signing.PrivateKey? = nil
    ) async -> Bool {
        guard socialState.connectionMode == .cloudflare,
              let host = socialState.connectedHubHost,
              let hubURL = CloudflareAvatarClient.hubURL(fromHostOrURL: host),
              let data = socialState.shareableProfileAvatarData,
              let hash = socialState.shareableProfileAvatarHash else {
            return false
        }

        let key = signingKey ?? resolveSigningKey()
        let encoded = EncodedPeerAvatar(
            data: data,
            mimeType: "image/jpeg",
            sha256Hex: hash,
            pixelWidth: PeerAvatarCodec.targetPixelDimension,
            pixelHeight: PeerAvatarCodec.targetPixelDimension
        )
        let userId = Self.normalizedUserId(from: settings.userICode)

        socialState.profileAvatarSyncState = .syncing
        saveState()

        do {
            let result = try await cloudflareAvatarClient.uploadProfileAvatar(
                hubBaseURL: hubURL,
                userId: userId,
                encoded: encoded,
                signingKey: key,
                existingAvatarKey: socialState.shareableProfileAvatarKeyData
            )
            socialState.profileAvatarETag = result.receipt.etag
            socialState.profileAvatarSyncedAt = Date(timeIntervalSince1970: TimeInterval(result.receipt.updatedAt))
            socialState.shareableProfileAvatarKeyData = result.encrypted.avatarKeyData
            socialState.profileAvatarSyncState = .synced
            saveState()
            return true
        } catch {
            socialState.profileAvatarSyncState = .failed
            saveState()
            return false
        }
    }

    /// Removes the user's encrypted avatar row from their Cloudflare D1 hub (`DELETE /profile/avatar`).
    public func deleteOwnProfileAvatarFromD1(
        signingKey: Curve25519.Signing.PrivateKey? = nil
    ) async {
        guard socialState.connectionMode == .cloudflare,
              let host = socialState.connectedHubHost,
              let hubURL = CloudflareAvatarClient.hubURL(fromHostOrURL: host) else {
            return
        }
        let key = signingKey ?? resolveSigningKey()
        let userId = Self.normalizedUserId(from: settings.userICode)
        try? await cloudflareAvatarClient.deleteProfileAvatar(
            hubBaseURL: hubURL,
            userId: userId,
            signingKey: key
        )
        socialState.profileAvatarETag = nil
        socialState.profileAvatarSyncedAt = nil
        socialState.profileAvatarSyncState = .localOnly
        socialState.shareableProfileAvatarKeyData = nil
        saveState()
    }

    /// Refreshes a friend's encrypted peer avatar from D1 using `PeerAvatarCache` + `If-None-Match`.
    @discardableResult
    public func refreshPeerAvatarFromD1(
        friendId: UUID,
        avatarKeyData: Data,
        expectedHash: String,
        signingKey: Curve25519.Signing.PrivateKey? = nil,
        avatarGrantToken: String? = nil
    ) async -> Bool {
        guard socialState.connectionMode == .cloudflare,
              let host = socialState.connectedHubHost,
              let hubURL = CloudflareAvatarClient.hubURL(fromHostOrURL: host),
              let friendIndex = socialState.friends.firstIndex(where: { $0.id == friendId }) else {
            return false
        }

        let friend = socialState.friends[friendIndex]
        let targetUserId = Self.normalizedUserId(from: friend.uCode)
        let callerUserId = Self.normalizedUserId(from: settings.userICode)
        let cached = peerAvatarCache.cachedEntry(forPeerId: targetUserId)
        let key = signingKey ?? resolveSigningKey()

        do {
            let result = try await cloudflareAvatarClient.fetchPeerAvatar(
                hubBaseURL: hubURL,
                callerUserId: callerUserId,
                targetUserId: targetUserId,
                avatarKeyData: avatarKeyData,
                expectedHash: expectedHash,
                cachedETag: cached?.etag,
                signingKey: key,
                avatarGrantToken: avatarGrantToken
            )
            switch result {
            case .notModified:
                if let cached {
                    if let idx = socialState.friends.firstIndex(where: { $0.id == friendId }) {
                        socialState.friends[idx].avatarData = cached.data
                        socialState.friends[idx].avatarHash = cached.avatarHash
                        saveState()
                    }
                    return true
                }
                return false

            case .updated(let decoded, let rawData, let etag):
                try? peerAvatarCache.store(
                    data: rawData,
                    etag: etag,
                    avatarHash: decoded.sha256Hex,
                    forPeerId: targetUserId
                )
                if let idx = socialState.friends.firstIndex(where: { $0.id == friendId }) {
                    socialState.friends[idx].avatarData = rawData
                    socialState.friends[idx].avatarHash = decoded.sha256Hex
                    saveState()
                }
                return true

            case .notFound:
                peerAvatarCache.remove(forPeerId: targetUserId)
                return false
            }
        } catch {
            return false
        }
    }

    // MARK: - 1-Click Cloudflare OAuth 2.0 (PKCE) & Guaranteed Revocation

    /// Completes a 1-click Cloudflare OAuth callback, provisions `taskaty-hub` + `taskaty-hub-db`,
    /// IMMEDIATELY revokes the OAuth access token (never persisted to disk!), marks `.cloudflare` connected,
    /// and syncs the user's shareable peer avatar if one is ready.
    @discardableResult
    public func completeCloudflareOAuth(
        callbackURL: URL,
        challenge: CloudflareOAuthChallenge,
        clientId: String,
        workerSource: String,
        schemaSQL: String
    ) async -> Result<URL, CloudflareProvisionError> {
        let signKey = resolveSigningKey()
        let boxKey = Curve25519.KeyAgreement.PrivateKey()
        let userId = Self.normalizedUserId(from: settings.userICode)
        let signPubB64 = signKey.publicKey.rawRepresentation.base64EncodedString()
        let boxPubB64 = boxKey.publicKey.rawRepresentation.base64EncodedString()

        cloudflareProvisionStep = .authorizing
        lastCloudflareTokenRevoked = false

        do {
            let result = try await cloudflareOAuthProvisioner.provisionAndRevoke(
                callbackURL: callbackURL,
                challenge: challenge,
                clientId: clientId,
                workerSource: workerSource,
                schemaSQL: schemaSQL,
                localUserId: userId,
                localSignPubKeyB64: signPubB64,
                localBoxPubKeyB64: boxPubB64
            ) { [weak self] step in
                Task { @MainActor [weak self] in
                    self?.cloudflareProvisionStep = step
                }
            }
            lastCloudflareTokenRevoked = result.tokenRevoked
            socialState.connectionMode = .cloudflare
            socialState.connectedHubHost = result.hubBaseURL.host ?? result.hubBaseURL.absoluteString
            cloudflareProvisionStep = .connected
            saveState()

            if socialState.shareableProfileAvatarData != nil {
                _ = await syncOwnProfileAvatarToD1(signingKey: signKey)
            }
            return .success(result.hubBaseURL)
        } catch let error as CloudflareProvisionError {
            lastCloudflareTokenRevoked = true
            cloudflareProvisionStep = .failed
            return .failure(error)
        } catch {
            lastCloudflareTokenRevoked = true
            cloudflareProvisionStep = .failed
            return .failure(.invalidResponse)
        }
    }

    /// Disconnects Cloudflare without losing local tasks or friends.
    public func disconnectCloudflare() {
        socialState.connectionMode = .disconnected
        socialState.connectedHubHost = nil
        socialState.profileAvatarSyncState = .localOnly
        cloudflareProvisionStep = .idle
        saveState()
    }

    private func resolveSigningKey() -> Curve25519.Signing.PrivateKey {
        if let localSigningKey { return localSigningKey }
        let created = Curve25519.Signing.PrivateKey()
        localSigningKey = created
        return created
    }

    private static func normalizedUserId(from uCode: String) -> String {
        uCode.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    // MARK: - Morning Rollover Grace

    /// Local Gregorian calendar day key (`YYYY-MM-DD`) derived from `nowProvider()`.
    public var currentLocalDayKey: String {
        DashboardMetricsCalculator.dateKey(for: nowProvider(), calendar: calendar)
    }

    /// Unfinished `.thisDay` tasks strictly from yesterday's local calendar day,
    /// unless the rollover banner has already been dismissed for `currentLocalDayKey`.
    public var yesterdayUnfinishedTasks: [TaskItem] {
        let now = nowProvider()
        let cal = calendar
        let dayKey = DashboardMetricsCalculator.dateKey(for: now, calendar: cal)
        guard settings.dismissedRolloverDayKey != dayKey else { return [] }

        let startOfToday = cal.startOfDay(for: now)
        guard let yesterdayDate = cal.date(byAdding: .day, value: -1, to: startOfToday) else {
            return []
        }
        let yesterdayKey = DashboardMetricsCalculator.dateKey(for: yesterdayDate, calendar: cal)

        return archivedTasks.filter { task in
            guard !task.isCompleted, task.period == .thisDay else { return false }
            let createdKey = DashboardMetricsCalculator.dateKey(for: task.createdAt, calendar: cal)
            return createdKey == yesterdayKey
        }
    }

    /// Restores matching `yesterdayUnfinishedTasks` into Today with a fresh `.thisDay` deadline,
    /// preserving completed progression step states. Marks `dismissedRolloverDayKey = currentLocalDayKey`
    /// when all candidates are carried over.
    public func carryOverYesterdayTasks(taskIds: [UUID]? = nil) {
        let candidates = yesterdayUnfinishedTasks
        guard !candidates.isEmpty else { return }

        let targets: [TaskItem]
        if let taskIds {
            let idSet = Set(taskIds)
            targets = candidates.filter { idSet.contains($0.id) }
        } else {
            targets = candidates
        }
        guard !targets.isEmpty else { return }

        let carryAll = targets.count == candidates.count
        let now = nowProvider()
        let targetIDs = Set(targets.map(\.id))

        for var task in targets {
            guard !tasks.contains(where: { $0.id == task.id }) else { continue }
            task.createdAt = now
            task.period = .thisDay
            task.archivedAt = nil
            task.isCompleted = false
            task.completedAt = nil
            task.sortOrder = (tasks.map(\.sortOrder).max() ?? -1) + 1
            tasks.append(task)
        }
        archivedTasks.removeAll { targetIDs.contains($0.id) }

        if carryAll {
            settings.dismissedRolloverDayKey = DashboardMetricsCalculator.dateKey(for: now, calendar: calendar)
        }
        saveState(now: now)
    }

    /// Dismisses the Morning Rollover banner for the current local calendar day and persists.
    public func dismissRolloverBanner() {
        let dayKey = currentLocalDayKey
        guard settings.dismissedRolloverDayKey != dayKey else { return }
        settings.dismissedRolloverDayKey = dayKey
        saveState()
    }

    // MARK: - Ambient Focus Session

    /// Starts an ambient focus countdown for an active, incomplete task.
    /// Clamps `durationMinutes` to `1...480` and uses wall-clock `targetEndDate` tracking.
    public func startFocus(taskId: UUID, durationMinutes: Int = 25) {
        guard let task = tasks.first(where: { $0.id == taskId && !$0.isCompleted }) else { return }
        let safeMinutes = min(max(durationMinutes, 1), 480)
        let safeDuration = TimeInterval(safeMinutes * 60)
        let now = nowProvider()
        activeFocusSession = ActiveFocusSession(
            taskId: task.id,
            taskTitle: task.title,
            durationSeconds: safeDuration,
            remainingSeconds: safeDuration,
            isPaused: false,
            startedAt: now,
            targetEndDate: now.addingTimeInterval(safeDuration)
        )
        startFocusTimerIfNeeded()
    }

    /// Pauses or resumes the active focus session, reconciling against wall-clock time on pause.
    public func togglePauseFocus() {
        guard var session = activeFocusSession else { return }
        let now = nowProvider()
        if !session.isPaused {
            let remaining = session.syncRemaining(at: now)
            if remaining <= 0 {
                stopFocus()
                return
            }
            session.isPaused = true
            session.targetEndDate = nil
            activeFocusSession = session
            stopFocusTimer()
        } else {
            session.isPaused = false
            session.targetEndDate = now.addingTimeInterval(session.remainingSeconds)
            activeFocusSession = session
            startFocusTimerIfNeeded()
        }
    }

    /// Resets the active focus session back to full duration in a paused state.
    public func resetFocus() {
        guard var session = activeFocusSession else { return }
        session.remainingSeconds = session.durationSeconds
        session.isPaused = true
        session.targetEndDate = nil
        activeFocusSession = session
        stopFocusTimer()
    }

    /// Ends the active focus session and invalidates the 1-second focus timer.
    public func stopFocus() {
        stopFocusTimer()
        activeFocusSession = nil
    }

    /// Advances the active focus countdown when unpaused; stops gracefully once remaining reaches `0`.
    public func tickFocus(elapsedSeconds: TimeInterval = 1.0) {
        guard elapsedSeconds.isFinite, elapsedSeconds > 0,
              var session = activeFocusSession,
              !session.isPaused else { return }
        let now = nowProvider()
        let updatedRemaining = max(0, session.remainingSeconds - elapsedSeconds)
        if updatedRemaining <= 0 {
            stopFocus()
        } else {
            session.remainingSeconds = updatedRemaining
            session.targetEndDate = now.addingTimeInterval(updatedRemaining)
            activeFocusSession = session
        }
    }

    /// Reconciles running focus countdown against wall-clock `now` (used on sleep/wake & timer ticks).
    private func reconcileFocusToWallClock(now: Date) {
        guard var session = activeFocusSession, !session.isPaused else { return }
        let remaining = session.syncRemaining(at: now)
        if remaining <= 0 {
            stopFocus()
        } else {
            activeFocusSession = session
        }
    }

    // MARK: - Task CRUD & Period Management

    /// Creates and immediately starts a new task (no explicit "Start" step required).
    /// Defaults to `.thisDay` (expires at next local 12:00 AM).
    /// If created within the pre-midnight alert window (default 3 hours before 12:00 AM),
    /// populates `activePreMidnightPrompt` and fires `onPreMidnightPrompt`.
    @discardableResult
    public func addTask(
        title: String,
        period: TaskPeriod = .thisDay,
        isProgression: Bool = false,
        steps: [String] = [],
        createdAt: Date? = nil
    ) -> TaskItem? {
        let trimmedTitle = TaskTextSanitizer.sanitize(title, maxLength: TaskTextSanitizer.maxTaskTitleLength)
        guard !trimmedTitle.isEmpty else { return nil }

        let timestamp = createdAt ?? nowProvider()
        let cleanedSteps = Array(
            steps
                .map { TaskTextSanitizer.sanitize($0, maxLength: TaskTextSanitizer.maxStepTitleLength) }
                .filter { !$0.isEmpty }
                .prefix(TaskTextSanitizer.maxStepsPerTask)
        ).map { ProgressionStep(title: $0) }

        let nextOrder = (tasks.map(\.sortOrder).max() ?? -1) + 1
        let item = TaskItem(
            title: trimmedTitle,
            isCompleted: false,
            completedAt: nil,
            createdAt: timestamp,
            period: period.normalized,
            isProgression: isProgression || !cleanedSteps.isEmpty,
            steps: cleanedSteps,
            sortOrder: nextOrder,
            archivedAt: nil
        )

        tasks.append(item)
        if !isSeedingDemoTasks {
            TaskPredictionEngine.record(title: item.title, at: timestamp, into: &titleHistory)
        }
        saveState(now: timestamp)

        if item.period == .thisDay,
           settings.preMidnightAlertEnabled,
           DayProgressCalculator.isWithinPreMidnightWindow(
               date: timestamp,
               thresholdHours: settings.preMidnightThresholdHours,
               calendar: calendar
           ) {
            let remaining = DayProgressCalculator.timeUntilMidnight(from: timestamp, calendar: calendar)
            let prompt = PreMidnightPrompt(
                taskId: item.id,
                taskTitle: item.title,
                timeUntilMidnight: remaining,
                createdAt: timestamp
            )
            activePreMidnightPrompt = prompt
            onPreMidnightPrompt?(prompt)
        }

        return item
    }

    /// Toggles overall completion for a task.
    /// For progression tasks with steps, toggling completion synchronizes steps so state stays consistent,
    /// while individual steps remain independently toggleable via `toggleProgressionStep`.
    public func toggleTaskCompletion(taskId: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        let now = nowProvider()
        let newCompleted = !tasks[index].isCompleted
        tasks[index].isCompleted = newCompleted
        tasks[index].completedAt = newCompleted ? now : nil

        if tasks[index].isProgression && !tasks[index].steps.isEmpty {
            for stepIdx in tasks[index].steps.indices {
                tasks[index].steps[stepIdx].isCompleted = newCompleted
                tasks[index].steps[stepIdx].completedAt = newCompleted ? now : nil
            }
        }
        if newCompleted, activeFocusSession?.taskId == taskId {
            stopFocus()
        }
        if newCompleted, activePreMidnightPrompt?.taskId == taskId {
            activePreMidnightPrompt = nil
        }
        saveState(now: now)
    }

    /// Updates a task's title (ignores whitespace-only input).
    public func updateTaskTitle(taskId: UUID, title: String) {
        let trimmed = TaskTextSanitizer.sanitize(title, maxLength: TaskTextSanitizer.maxTaskTitleLength)
        guard !trimmed.isEmpty,
              let index = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        tasks[index].title = trimmed
        if let prompt = activePreMidnightPrompt, prompt.taskId == taskId {
            activePreMidnightPrompt = PreMidnightPrompt(
                taskId: prompt.taskId,
                taskTitle: trimmed,
                timeUntilMidnight: prompt.timeUntilMidnight,
                formattedRemaining: prompt.formattedRemaining,
                createdAt: prompt.createdAt
            )
        }
        if let session = activeFocusSession, session.taskId == taskId {
            activeFocusSession = ActiveFocusSession(
                taskId: session.taskId,
                taskTitle: trimmed,
                durationSeconds: session.durationSeconds,
                remainingSeconds: session.remainingSeconds,
                isPaused: session.isPaused,
                startedAt: session.startedAt,
                targetEndDate: session.targetEndDate
            )
        }
        saveState()
    }

    /// Changes a task's active period (`.thisDay`, `.twentyFourHours`, or `.customHours(Int)`).
    public func updateTaskPeriod(taskId: UUID, period: TaskPeriod) {
        guard let index = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        let normalized = period.normalized
        tasks[index].period = normalized
        if activePreMidnightPrompt?.taskId == taskId, normalized != .thisDay {
            activePreMidnightPrompt = nil
        }
        saveState()
    }

    /// Reorders active tasks and updates their `sortOrder`.
    public func reorderTasks(fromOffsets source: IndexSet, toOffset destination: Int) {
        moveElements(in: &tasks, fromOffsets: source, toOffset: destination)
        reindexSortOrder()
        saveState()
    }

    /// Permanently deletes an active task.
    public func deleteTask(taskId: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        tasks.remove(at: index)
        if activePreMidnightPrompt?.taskId == taskId {
            activePreMidnightPrompt = nil
        }
        if activeFocusSession?.taskId == taskId {
            stopFocus()
        }
        reindexSortOrder()
        saveState()
    }

    // MARK: - Progression Task Management

    /// Converts a normal task into a progression task, optionally seeding initial milestone steps.
    public func convertToProgression(taskId: UUID, initialSteps: [String] = []) {
        guard let index = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        let now = nowProvider()
        tasks[index].isProgression = true

        let remainingSlots = max(0, TaskTextSanitizer.maxStepsPerTask - tasks[index].steps.count)
        let cleaned = Array(
            initialSteps
                .map { TaskTextSanitizer.sanitize($0, maxLength: TaskTextSanitizer.maxStepTitleLength) }
                .filter { !$0.isEmpty }
                .prefix(remainingSlots)
        ).map { ProgressionStep(title: $0) }

        if !cleaned.isEmpty {
            tasks[index].steps.append(contentsOf: cleaned)
        }
        if !tasks[index].steps.isEmpty {
            syncProgressionCompletion(at: index, now: now)
        }
        saveState(now: now)
    }

    /// Converts a progression task back to a standard task.
    public func convertToNormalTask(taskId: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        tasks[index].isProgression = false
        saveState()
    }

    /// Appends a new milestone step to a task (automatically promoting it to a progression task).
    @discardableResult
    public func addProgressionStep(
        taskId: UUID,
        title: String,
        iconName: String? = nil
    ) -> ProgressionStep? {
        let trimmed = TaskTextSanitizer.sanitize(title, maxLength: TaskTextSanitizer.maxStepTitleLength)
        guard !trimmed.isEmpty,
              let index = tasks.firstIndex(where: { $0.id == taskId }),
              tasks[index].steps.count < TaskTextSanitizer.maxStepsPerTask else { return nil }

        let now = nowProvider()
        let step = ProgressionStep(title: trimmed, iconName: iconName)
        tasks[index].isProgression = true
        tasks[index].steps.append(step)
        syncProgressionCompletion(at: index, now: now)
        saveState(now: now)
        return step
    }

    /// Manually toggles any individual progression step in any order.
    /// Completing all steps marks the parent progression task complete; unchecking any step unmarks it.
    public func toggleProgressionStep(taskId: UUID, stepId: UUID) {
        guard let taskIndex = tasks.firstIndex(where: { $0.id == taskId }),
              let stepIndex = tasks[taskIndex].steps.firstIndex(where: { $0.id == stepId }) else {
            return
        }
        let now = nowProvider()
        let newCompleted = !tasks[taskIndex].steps[stepIndex].isCompleted
        tasks[taskIndex].steps[stepIndex].isCompleted = newCompleted
        tasks[taskIndex].steps[stepIndex].completedAt = newCompleted ? now : nil
        syncProgressionCompletion(at: taskIndex, now: now)
        saveState(now: now)
    }

    /// Updates a progression step's title (and optionally its SF Symbol `iconName`).
    public func updateProgressionStep(
        taskId: UUID,
        stepId: UUID,
        title: String,
        iconName: String? = nil
    ) {
        let trimmed = TaskTextSanitizer.sanitize(title, maxLength: TaskTextSanitizer.maxStepTitleLength)
        guard !trimmed.isEmpty,
              let taskIndex = tasks.firstIndex(where: { $0.id == taskId }),
              let stepIndex = tasks[taskIndex].steps.firstIndex(where: { $0.id == stepId }) else {
            return
        }
        tasks[taskIndex].steps[stepIndex].title = trimmed
        if let iconName {
            tasks[taskIndex].steps[stepIndex].iconName = iconName
        }
        saveState()
    }

    /// Removes a milestone step from a progression task and recalculates overall completion.
    public func deleteProgressionStep(taskId: UUID, stepId: UUID) {
        guard let taskIndex = tasks.firstIndex(where: { $0.id == taskId }),
              let stepIndex = tasks[taskIndex].steps.firstIndex(where: { $0.id == stepId }) else {
            return
        }
        let now = nowProvider()
        tasks[taskIndex].steps.remove(at: stepIndex)
        if !tasks[taskIndex].steps.isEmpty {
            syncProgressionCompletion(at: taskIndex, now: now)
        }
        saveState(now: now)
    }

    /// Reorders milestone steps within a progression task.
    public func reorderProgressionSteps(taskId: UUID, fromOffsets source: IndexSet, toOffset destination: Int) {
        guard let taskIndex = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        moveElements(in: &tasks[taskIndex].steps, fromOffsets: source, toOffset: destination)
        saveState()
    }

    // MARK: - Pre-Midnight Prompt Actions

    /// One-tap action switching a task to `.twentyFourHours`, preserving its original `createdAt`
    /// and dismissing any active pre-midnight prompt for that task.
    public func switchTaskTo24h(taskId: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskId }) else {
            if activePreMidnightPrompt?.taskId == taskId {
                activePreMidnightPrompt = nil
            }
            return
        }
        tasks[index].period = .twentyFourHours
        if activePreMidnightPrompt?.taskId == taskId {
            activePreMidnightPrompt = nil
        }
        saveState()
    }

    /// Dismisses the active pre-midnight prompt (keeping the task on `.thisDay`).
    public func dismissPreMidnightPrompt() {
        activePreMidnightPrompt = nil
    }

    // MARK: - Expiration Sweep & Archived History

    /// Evaluates all active tasks against `now` (defaulting to `nowProvider()`), archiving expired tasks,
    /// pruning archived history older than 7 days, and updating `dayProgress`.
    @discardableResult
    public func performExpirationSweep(now: Date? = nil) -> [TaskItem] {
        let currentNow = now ?? nowProvider()
        let cal = calendar
        let previousDayKey = DashboardMetricsCalculator.dateKey(for: lastSweepDate, calendar: cal)
        let currentDayKey = DashboardMetricsCalculator.dateKey(for: currentNow, calendar: cal)
        let dayChanged = currentDayKey != previousDayKey

        dayProgress = min(max(DayProgressCalculator.dayProgress(for: currentNow, calendar: cal), 0.0), 1.0)
        lastSweepDate = currentNow

        var remaining: [TaskItem] = []
        var expired: [TaskItem] = []
        remaining.reserveCapacity(tasks.count)

        for var task in tasks {
            // Backward clock-skew guard: never falsely expire a task if system clock jumped earlier than `createdAt`.
            if currentNow < task.createdAt {
                remaining.append(task)
            } else if task.isExpired(at: currentNow, calendar: cal) {
                task.archivedAt = currentNow
                expired.append(task)
            } else {
                remaining.append(task)
            }
        }

        let prunedArchived = persistence.pruneOldArchivedTasks(
            expired + archivedTasks,
            referenceDate: currentNow,
            calendar: cal
        )
        let archivedChanged = prunedArchived != archivedTasks

        if !expired.isEmpty {
            // Commit honest daily & recurring records permanently BEFORE 7-day archive pruning.
            DashboardMetricsCalculator.commitTasks(
                expired,
                into: &dailyRecords,
                recurringRecords: &recurringRecords,
                calendar: cal
            )
            DashboardMetricsCalculator.pruneRecords(
                dailyRecords: &dailyRecords,
                recurringRecords: &recurringRecords,
                referenceDate: currentNow,
                calendar: cal
            )

            tasks = remaining
            reindexSortOrder()
            archivedTasks = prunedArchived
            lastMidnightResetCount = expired.count

            if let prompt = activePreMidnightPrompt,
               expired.contains(where: { $0.id == prompt.taskId }) {
                activePreMidnightPrompt = nil
            }

            if let focusTaskId = activeFocusSession?.taskId,
               expired.contains(where: { $0.id == focusTaskId }) {
                stopFocus()
            }

            saveState(now: currentNow)
            onTasksExpired?(expired)
        } else if archivedChanged || dayChanged {
            let oldDaily = dailyRecords
            let oldRecurring = recurringRecords
            if dayChanged {
                DashboardMetricsCalculator.pruneRecords(
                    dailyRecords: &dailyRecords,
                    recurringRecords: &recurringRecords,
                    referenceDate: currentNow,
                    calendar: cal
                )
            }
            archivedTasks = prunedArchived
            if archivedChanged || dailyRecords != oldDaily || recurringRecords != oldRecurring {
                saveState(now: currentNow)
            }
        }

        return expired
    }

    /// Recomputes `dayProgress` for the perimeter progress ring.
    public func refreshDayProgress(now: Date? = nil) {
        let currentNow = now ?? nowProvider()
        dayProgress = min(max(DayProgressCalculator.dayProgress(for: currentNow, calendar: calendar), 0.0), 1.0)
    }

    /// Restores an archived task back into the active list with a fresh start timestamp.
    @discardableResult
    public func restoreArchivedTask(taskId: UUID, period: TaskPeriod = .thisDay) -> TaskItem? {
        guard let index = archivedTasks.firstIndex(where: { $0.id == taskId }) else { return nil }
        let now = nowProvider()
        var restored = archivedTasks.remove(at: index)
        if tasks.contains(where: { $0.id == restored.id }) {
            saveState(now: now)
            return nil
        }
        restored.createdAt = now
        restored.period = period.normalized
        restored.archivedAt = nil
        restored.isCompleted = false
        restored.completedAt = nil
        for stepIdx in restored.steps.indices {
            restored.steps[stepIdx].isCompleted = false
            restored.steps[stepIdx].completedAt = nil
        }
        restored.sortOrder = (tasks.map(\.sortOrder).max() ?? -1) + 1
        tasks.append(restored)
        saveState(now: now)
        return restored
    }

    /// Deletes a single item from archived history.
    public func deleteArchivedTask(taskId: UUID) {
        archivedTasks.removeAll { $0.id == taskId }
        saveState()
    }

    /// Clears all archived history.
    public func clearArchivedTasks() {
        archivedTasks.removeAll()
        saveState()
    }

    // MARK: - Settings

    /// Updates user preferences via an inout closure and persists immediately.
    public func updateSettings(_ transform: (inout AppSettings) -> Void) {
        var updated = settings
        transform(&updated)
        updateSettings(updated)
    }

    /// Replaces user preferences, syncing Launch at Login if changed, and persists immediately.
    public func updateSettings(_ newSettings: AppSettings) {
        var sanitized = newSettings
        sanitized.islandPopupIntervalHours = AppSettings.sanitizePopupInterval(sanitized.islandPopupIntervalHours)
        sanitized.preMidnightThresholdHours = AppSettings.sanitizePreMidnightThreshold(sanitized.preMidnightThresholdHours)
        sanitized.userDisplayName = AppSettings.sanitizeDisplayName(sanitized.userDisplayName)
        sanitized.userICode = AppSettings.sanitizeICode(sanitized.userICode)
        sanitized.profileAvatar.cropOffsetX = ProfileAvatarConfig.clampOffset(sanitized.profileAvatar.cropOffsetX)
        sanitized.profileAvatar.cropOffsetY = ProfileAvatarConfig.clampOffset(sanitized.profileAvatar.cropOffsetY)
        sanitized.profileAvatar.cropScale = ProfileAvatarConfig.clampScale(sanitized.profileAvatar.cropScale)

        if sanitized.launchAtLogin != settings.launchAtLogin {
            let ok = LaunchAtLoginManager.setEnabled(sanitized.launchAtLogin)
            if LaunchAtLoginManager.isBundledApp && !ok {
                sanitized.launchAtLogin = LaunchAtLoginManager.isEnabled
            }
        }

        settings = sanitized
        saveState()
    }

    /// Updates the selected app icon concept and theme and persists immediately.
    public func updateAppIcon(_ config: AppIconConfig) {
        guard settings.appIcon != config else { return }
        settings.appIcon = config
        saveState()
    }

    /// Updates the user's display name (trims whitespace, clamps to `AppSettings.maxUserDisplayNameLength`)
    /// and persists immediately.
    public func updateUserDisplayName(_ rawName: String) {
        let clamped = AppSettings.sanitizeDisplayName(rawName)
        guard settings.userDisplayName != clamped else { return }
        settings.userDisplayName = clamped
        saveState()
    }

    // MARK: - Profile Avatar Management (Lossless)

    /// Persists the selected profile image verbatim (byte-for-byte, zero re-encoding) alongside
    /// non-destructive circular crop metadata. Cleans up old avatar files only after `saveState()` succeeds.
    public func setProfileAvatar(
        from sourceURL: URL,
        cropOffsetX: Double = 0.0,
        cropOffsetY: Double = 0.0,
        cropScale: Double = 1.0
    ) throws {
        let previousAvatar = settings.profileAvatar
        let saved = try avatarStorage.saveOriginalImage(from: sourceURL, cleanupPrevious: false)
        settings.profileAvatar = ProfileAvatarConfig(
            filename: saved.filename,
            cropOffsetX: cropOffsetX,
            cropOffsetY: cropOffsetY,
            cropScale: cropScale,
            pixelWidth: saved.pixelWidth,
            pixelHeight: saved.pixelHeight,
            fileSizeBytes: saved.fileSizeBytes
        )
        saveState()
        if lastSaveError == nil {
            avatarStorage.cleanupPreviousAvatars(keeping: saved.filename)
        } else {
            // Roll back new file and restore previous metadata if persistence failed.
            avatarStorage.removeAvatar(filename: saved.filename)
            settings.profileAvatar = previousAvatar
        }
    }

    /// Updates only the non-destructive crop framing metadata without touching or rewriting
    /// the original stored image bytes on disk.
    public func updateProfileAvatarCrop(offsetX: Double, offsetY: Double, scale: Double) {
        guard settings.profileAvatar.hasImage, profileAvatarURL != nil else { return }
        settings.profileAvatar.cropOffsetX = ProfileAvatarConfig.clampOffset(offsetX)
        settings.profileAvatar.cropOffsetY = ProfileAvatarConfig.clampOffset(offsetY)
        settings.profileAvatar.cropScale = ProfileAvatarConfig.clampScale(scale)
        saveState()
    }

    /// Removes the stored profile avatar image from disk and clears avatar metadata.
    public func removeProfileAvatar() {
        avatarStorage.removeAvatar(filename: settings.profileAvatar.filename)
        settings.profileAvatar = ProfileAvatarConfig()
        saveState()
    }

    // MARK: - Dashboard Analytics

    /// Computes a live, honest `DashboardSnapshot` for the requested timeframe, merging
    /// persisted history with current active tasks so toggling any task updates metrics instantly.
    public func dashboardSnapshot(
        for timeframe: DashboardTimeframe,
        now: Date? = nil
    ) -> DashboardSnapshot {
        DashboardMetricsCalculator.compute(
            timeframe: timeframe,
            activeTasks: tasks,
            dailyRecords: dailyRecords,
            recurringRecords: recurringRecords,
            now: now ?? nowProvider(),
            calendar: calendar
        )
    }

    // MARK: - Predictive Task Input

    /// Returns the best inline ghost-text prediction learned from past tasks, or `nil` on cold start.
    public func predictTaskTitle(for input: String) -> TaskTitlePrediction? {
        TaskPredictionEngine.predict(for: input, history: titleHistory, now: nowProvider())
    }

    /// Clears all learned task title predictions from memory and disk.
    public func clearTitleHistory() {
        guard !titleHistory.isEmpty else { return }
        titleHistory.removeAll()
        saveState()
    }

    // MARK: - Demo Seed (Explicit Opt-In Only)

    /// Seeds clean sample tasks for `--demo` mode, SwiftUI Previews, or verification screenshots.
    /// Never called automatically on normal first launch.
    public func seedDemoTasks() {
        guard tasks.isEmpty else { return }
        isSeedingDemoTasks = true
        defer { isSeedingDemoTasks = false }
        let now = nowProvider()

        _ = addTask(
            title: "Finalize Q2 architecture review",
            period: .thisDay,
            createdAt: now.addingTimeInterval(-3600)
        )
        if let completedTask = addTask(
            title: "Ship Dynamic Island spring polish",
            period: .thisDay,
            createdAt: now.addingTimeInterval(-5400)
        ) {
            toggleTaskCompletion(taskId: completedTask.id)
        }
        _ = addTask(
            title: "Prepare keynote prototype deck",
            period: .twentyFourHours,
            createdAt: now.addingTimeInterval(-1800)
        )

        if let progression = addTask(
            title: "Launch Taskaty v1.0",
            period: .thisDay,
            isProgression: true,
            steps: [
                "Design obsidian & glass tokens",
                "Build Core store & midnight engine",
                "Wire Dynamic Island & menu bar",
                "Run full verification & package .app"
            ],
            createdAt: now.addingTimeInterval(-7200)
        ) {
            if progression.steps.count >= 2 {
                toggleProgressionStep(taskId: progression.id, stepId: progression.steps[0].id)
                toggleProgressionStep(taskId: progression.id, stepId: progression.steps[1].id)
            }
        }
        // Clear any pre-midnight prompt that demo seeding might trigger late at night
        activePreMidnightPrompt = nil
        seedDemoDashboardHistory(referenceDate: now)
    }

    /// Populates realistic multi-month historical records strictly during explicit demo seeding
    /// (never called on normal fresh launches).
    private func seedDemoDashboardHistory(referenceDate: Date) {
        guard dailyRecords.isEmpty else { return }
        let todayStart = calendar.startOfDay(for: referenceDate)

        let recurringCatalog: [(key: String, title: String, probability: Int)] = [
            ("review pull requests", "Review pull requests", 82),
            ("morning deep work", "Morning deep work", 76),
            ("ship daily update", "Ship daily update", 68),
            ("plan tomorrow's focus", "Plan tomorrow's focus", 60)
        ]

        // Populate 220 past days with deterministic, believable variation
        for daysAgo in 1...220 {
            guard let dayDate = calendar.date(byAdding: .day, value: -daysAgo, to: todayStart) else { continue }
            let key = DashboardMetricsCalculator.dateKey(for: dayDate, calendar: calendar)
            let weekday = calendar.component(.weekday, from: dayDate)
            let isWeekend = (weekday == 1 || weekday == 7)
            let hash = (daysAgo * 37 + weekday * 13) % 100

            // Occasional rest days (keep last 11 days active for a convincing current streak)
            if daysAgo > 11 && ((isWeekend && hash < 52) || hash < 16) {
                continue
            }

            let total = isWeekend ? (2 + (hash % 3)) : (4 + (hash % 4))
            let completed: Int
            if daysAgo <= 7 {
                completed = min(total, max(total - (hash % 2), 1))
            } else if hash > 72 {
                completed = total
            } else if hash > 38 {
                completed = max(1, total - 1)
            } else {
                completed = max(1, total / 2)
            }

            let rescues = (completed > 1 && (daysAgo % 4 == 0)) ? 1 : 0
            let thisDay = max(0, completed - rescues)
            let progressions = (completed >= 2 && (daysAgo % 3 == 0)) ? 1 : 0
            let steps = progressions * 3 + (daysAgo % 2)

            dailyRecords[key] = DailyCompletionRecord(
                dateKey: key,
                completedCount: completed,
                totalCount: total,
                thisDayCompleted: thisDay,
                twentyFourHourRescues: rescues,
                progressionsFinished: progressions,
                progressionStepsChecked: steps
            )

            for item in recurringCatalog {
                let rHash = (daysAgo * 29 + item.title.count * 17) % 100
                if daysAgo <= 14 || rHash < item.probability {
                    var rec = recurringRecords[item.key] ?? RecurringTitleRecord(
                        normalizedKey: item.key,
                        title: item.title
                    )
                    rec.plannedDateKeys.append(key)
                    if rHash < item.probability {
                        rec.completedDateKeys.append(key)
                    }
                    recurringRecords[item.key] = rec
                }
            }
        }

        for key in recurringRecords.keys {
            if var entry = recurringRecords[key] {
                entry.plannedDateKeys = Array(Set(entry.plannedDateKeys)).sorted()
                entry.completedDateKeys = Array(Set(entry.completedDateKeys)).sorted()
                recurringRecords[key] = entry
            }
        }
        saveState(now: referenceDate)
    }

    // MARK: - Private Helpers

    private func syncProgressionCompletion(at taskIndex: Int, now: Date) {
        let steps = tasks[taskIndex].steps
        guard !steps.isEmpty else { return }
        let allCompleted = steps.allSatisfy(\.isCompleted)
        tasks[taskIndex].isCompleted = allCompleted
        tasks[taskIndex].completedAt = allCompleted ? (tasks[taskIndex].completedAt ?? now) : nil
        if allCompleted, activeFocusSession?.taskId == tasks[taskIndex].id {
            stopFocus()
        }
        if allCompleted, activePreMidnightPrompt?.taskId == tasks[taskIndex].id {
            activePreMidnightPrompt = nil
        }
    }

    private func reindexSortOrder() {
        for idx in tasks.indices {
            tasks[idx].sortOrder = idx
        }
    }

    private func saveState(now: Date? = nil) {
        let snapshot = PersistedState(
            schemaVersion: PersistedState.currentSchemaVersion,
            tasks: tasks,
            archivedTasks: archivedTasks,
            settings: settings,
            titleHistory: titleHistory,
            dailyRecords: dailyRecords,
            recurringRecords: recurringRecords,
            socialState: socialState,
            lastSavedAt: now ?? nowProvider()
        )
        do {
            try persistence.save(snapshot)
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    private static func capAndDeduplicateHistory(
        _ entries: [TaskTitleHistoryEntry],
        maxEntries: Int = TaskPredictionEngine.defaultMaxEntries
    ) -> [TaskTitleHistoryEntry] {
        var merged: [String: TaskTitleHistoryEntry] = [:]
        for entry in entries {
            let key = entry.normalizedKey.isEmpty
                ? TaskPredictionEngine.normalizeKey(entry.title)
                : entry.normalizedKey
            guard !key.isEmpty, !entry.title.isEmpty else { continue }
            if var existing = merged[key] {
                existing.useCount = max(existing.useCount, entry.useCount)
                if entry.lastUsedAt > existing.lastUsedAt {
                    existing.title = entry.title
                    existing.lastUsedAt = entry.lastUsedAt
                }
                if entry.firstUsedAt < existing.firstUsedAt {
                    existing.firstUsedAt = entry.firstUsedAt
                }
                merged[key] = existing
            } else {
                var copy = entry
                copy.normalizedKey = key
                merged[key] = copy
            }
        }
        let sorted = merged.values.sorted { lhs, rhs in
            if lhs.useCount != rhs.useCount { return lhs.useCount > rhs.useCount }
            return lhs.lastUsedAt > rhs.lastUsedAt
        }
        return Array(sorted.prefix(max(1, maxEntries)))
    }

    private func moveElements<T>(in array: inout [T], fromOffsets source: IndexSet, toOffset destination: Int) {
        let validSource = source.filter { $0 >= 0 && $0 < array.count }.sorted()
        guard !validSource.isEmpty else { return }
        let clampedDest = min(max(destination, 0), array.count)
        let movedItems = validSource.map { array[$0] }
        let removedBeforeDest = validSource.filter { $0 < clampedDest }.count
        for index in validSource.reversed() {
            array.remove(at: index)
        }
        let insertionIndex = max(0, min(clampedDest - removedBeforeDest, array.count))
        array.insert(contentsOf: movedItems, at: insertionIndex)
    }

    // MARK: - Timers & System Observers

    private func startLifecycleMonitoring() {
        // 30-second periodic sweep + day progress update (near-zero CPU).
        let periodic = Timer(timeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.performExpirationSweep()
            }
        }
        periodic.tolerance = 3.0
        RunLoop.main.add(periodic, forMode: .common)
        self.periodicTimer = periodic

        scheduleNextMidnightTimer()

        let dayChangedToken = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemTimeBoundaryEvent()
            }
        }
        let tzChangedToken = NotificationCenter.default.addObserver(
            forName: .NSSystemTimeZoneDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemTimeBoundaryEvent()
            }
        }
        let clockChangedToken = NotificationCenter.default.addObserver(
            forName: .NSSystemClockDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemTimeBoundaryEvent()
            }
        }
        defaultNotificationTokens = [dayChangedToken, tzChangedToken, clockChangedToken]

        #if canImport(AppKit)
        let wakeToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemTimeBoundaryEvent()
            }
        }
        workspaceNotificationTokens = [wakeToken]
        #endif
    }

    private func scheduleNextMidnightTimer() {
        midnightTimer?.invalidate()
        guard timersEnabled else { return }

        let now = nowProvider()
        let nextMidnight = DayProgressCalculator.nextMidnight(after: now, calendar: calendar)
        // Fire 50ms after exact midnight so `now >= expirationDate` is guaranteed.
        let delay = max(0.1, nextMidnight.timeIntervalSince(now) + 0.05)

        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.performExpirationSweep()
                self.scheduleNextMidnightTimer()
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.midnightTimer = timer
    }

    private func handleSystemTimeBoundaryEvent() {
        let now = nowProvider()
        performExpirationSweep(now: now)
        reconcileFocusToWallClock(now: now)
        scheduleNextMidnightTimer()
    }

    private func startFocusTimerIfNeeded() {
        stopFocusTimer()
        guard timersEnabled,
              let session = activeFocusSession,
              !session.isPaused else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.reconcileFocusToWallClock(now: self.nowProvider())
            }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.focusTimer = timer
    }

    private func stopFocusTimer() {
        focusTimer?.invalidate()
        focusTimer = nil
    }
}

private final class UncheckedSendableTimers: @unchecked Sendable {
    let timers: [Timer]
    init(_ timers: [Timer]) { self.timers = timers }
}
