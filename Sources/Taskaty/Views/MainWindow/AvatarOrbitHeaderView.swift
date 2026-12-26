import AppKit
import SwiftUI
import TaskatyCore

// MARK: - Verified In-Memory Peer Avatar Image Cache

@MainActor
private final class PeerAvatarImageCache {
    static let shared = PeerAvatarImageCache()

    private var entries: [String: NSImage] = [:]
    private var order: [String] = []
    private let maxEntries = 32

    func image(for data: Data?, expectedHash: String?) -> NSImage? {
        guard let data, !data.isEmpty else { return nil }
        let key = expectedHash ?? PeerAvatarCodec.sha256Hex(data)
        if let cached = entries[key] {
            return cached
        }
        guard let decoded = try? PeerAvatarCodec.decodeVerifiedAvatar(from: data, expectedHash: expectedHash) else {
            return nil
        }
        let nsImage = NSImage(
            cgImage: decoded.cgImage,
            size: NSSize(width: decoded.pixelWidth, height: decoded.pixelHeight)
        )
        if order.count >= maxEntries, let oldest = order.first {
            order.removeFirst()
            entries.removeValue(forKey: oldest)
        }
        entries[key] = nsImage
        order.append(key)
        return nsImage
    }
}

// MARK: - Top-Center Frameless Avatar + Balanced Wings + Red-Dot Hover Invitation

/// Minimal top-center user avatar locked dead-center with zero surrounding frame at rest.
/// - When 1+ incoming friend invitations are pending, displays ONLY a crisp `9×9pt` red circle
///   (`#FF453A`) with a `2pt` background cutout ring on the top-right (top-left in Arabic RTL).
/// - On hover, Balanced Wings (`36×36pt` real circular peer photos) fan out symmetrically left & right,
///   showing **pending requested friends inline right inside the same wings row** with a dashed
///   halo ring, a subtle `?` pending micro-badge, and crisp `✓` / `✕` circular micro-buttons beneath.
public struct AvatarOrbitHeaderView: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let store: TaskStore
    public let onOpenProfile: () -> Void
    public let forceOpenForSnapshot: Bool
    public let forcePlusHoverForSnapshot: Bool

    private let avatarSize: CGFloat = 52
    private let wingSize: CGFloat = 36
    private let wingStep: CGFloat = 54
    private let innerGapFromAvatar: CGFloat = 60

    @ViewState private var isOpen = false
    @ViewState private var isAvatarHovered = false
    @ViewState private var isBridgeHovered = false
    @ViewState private var isPlusHovered = false
    @ViewState private var hoveredFriendId: UUID?
    @ViewState private var hoveredPendingId: UUID?
    @ViewState private var hoveredPendingActionKey: String?
    @ViewState private var selectedFriendPopoverId: UUID?
    @ViewState private var showsConnectPopover = false
    @ViewState private var closeWorkItem: DispatchWorkItem?

    public init(
        store: TaskStore,
        onOpenProfile: @escaping () -> Void,
        forceOpenForSnapshot: Bool = false,
        forcePlusHoverForSnapshot: Bool = false
    ) {
        self.store = store
        self.onOpenProfile = onOpenProfile
        self.forceOpenForSnapshot = forceOpenForSnapshot
        self.forcePlusHoverForSnapshot = forcePlusHoverForSnapshot
    }

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    private var wingSlots: (left: [SocialWingSlot], right: [SocialWingSlot]) {
        store.balancedWingSlots
    }

    private var pendingInvites: [PendingFriendInvite] {
        store.socialState.pendingInvites
    }

    private var effectiveOpen: Bool {
        forceOpenForSnapshot
            || forcePlusHoverForSnapshot
            || isOpen
            || showsConnectPopover
            || selectedFriendPopoverId != nil
    }

    private var effectivePlusHover: Bool {
        forcePlusHoverForSnapshot || isPlusHovered
    }

    private var leftOuterSpan: CGFloat {
        let leftCount = wingSlots.left.count
        guard leftCount > 0 else { return 26 }
        return innerGapFromAvatar + CGFloat(leftCount - 1) * wingStep
    }

    private var plusOpenOffsetX: CGFloat {
        let rightCount = wingSlots.right.count
        guard rightCount > 0 else { return innerGapFromAvatar }
        return innerGapFromAvatar + CGFloat(rightCount) * wingStep
    }

    private var bridgeWidth: CGFloat {
        max(310, leftOuterSpan + plusOpenOffsetX + wingSize + 48)
    }

    private var hasVisiblePendingInWings: Bool {
        wingSlots.left.contains(where: \.isPending) || wingSlots.right.contains(where: \.isPending)
    }

    // Theme-matched colors for the outer '+' button (zero green)
    private var plusBackground: Color {
        if palette.isDark {
            switch palette.accentLight {
            case .white:
                return effectivePlusHover ? Color(hex: 0x17171C) : Color(hex: 0x131317)
            case .iceBlue:
                return effectivePlusHover ? Color(hex: 0x151A22) : Color(hex: 0x12151A)
            case .antho:
                return effectivePlusHover ? Color(hex: 0x262320) : Color(hex: 0x1F1D1B)
            }
        } else {
            switch palette.accentLight {
            case .white:
                return effectivePlusHover ? Color(hex: 0xE9E3D8) : Color(hex: 0xEEEAE1)
            case .iceBlue:
                return effectivePlusHover ? Color(hex: 0xE7EEF3) : Color(hex: 0xEEF1F3)
            case .antho:
                return effectivePlusHover ? Color(hex: 0xE9E4DA) : Color(hex: 0xEFECE5)
            }
        }
    }

    private var plusEdgeColor: Color {
        if palette.isDark {
            switch palette.accentLight {
            case .white:
                return effectivePlusHover ? Color.white.opacity(0.82) : Color.white.opacity(0.30)
            case .iceBlue:
                return effectivePlusHover ? Color(hex: 0x92D4FF).opacity(0.88) : Color(hex: 0x86CEFF).opacity(0.32)
            case .antho:
                return effectivePlusHover ? Color(hex: 0xD97757).opacity(0.88) : Color(hex: 0xD97757).opacity(0.36)
            }
        } else {
            switch palette.accentLight {
            case .white:
                return effectivePlusHover ? Color(hex: 0x1C1A18).opacity(0.72) : Color(hex: 0x1C1A18).opacity(0.30)
            case .iceBlue:
                return effectivePlusHover ? Color(hex: 0x2A6DA6).opacity(0.78) : Color(hex: 0x2A6DA6).opacity(0.30)
            case .antho:
                return effectivePlusHover ? Color(hex: 0xC15F3C).opacity(0.82) : Color(hex: 0xC15F3C).opacity(0.34)
            }
        }
    }

    private var plusGlyphColor: Color {
        if palette.isDark {
            switch palette.accentLight {
            case .white:
                return effectivePlusHover ? .white : Color(hex: 0xF5F5F7).opacity(0.78)
            case .iceBlue:
                return effectivePlusHover ? Color(hex: 0xEAF7FF) : Color(hex: 0xDAF0FF).opacity(0.82)
            case .antho:
                return effectivePlusHover ? Color(hex: 0xF8D8CC) : Color(hex: 0xEFECE6)
            }
        } else {
            switch palette.accentLight {
            case .white:
                return effectivePlusHover ? Color(hex: 0x1C1A18) : Color(hex: 0x1C1A18).opacity(0.72)
            case .iceBlue:
                return effectivePlusHover ? Color(hex: 0x1D5586) : Color(hex: 0x225886).opacity(0.78)
            case .antho:
                return effectivePlusHover ? Color(hex: 0xA84D2E) : Color(hex: 0x141413)
            }
        }
    }

    private var primaryShadowColor: Color {
        guard effectivePlusHover else { return .clear }
        if palette.isDark {
            switch palette.accentLight {
            case .white: return Color(red: 0.95, green: 0.96, blue: 1.0).opacity(0.24)
            case .iceBlue: return Color(hex: 0x6BBFFF).opacity(0.34)
            case .antho: return Color(hex: 0xD97757).opacity(0.34)
            }
        } else {
            switch palette.accentLight {
            case .white: return Color(hex: 0x1C1A18).opacity(0.18)
            case .iceBlue: return Color(hex: 0x2A6DA6).opacity(0.26)
            case .antho: return Color(hex: 0xC15F3C).opacity(0.24)
            }
        }
    }

    public var body: some View {
        // Keep physical orbit geometry strictly LTR so Balanced Wings stay perfectly symmetric
        // around the dead-center avatar in both English and Arabic RTL.
        ZStack(alignment: .center) {
            // Seamless invisible hover bridge covering avatar + left/right wings + inline ✓/✕ buttons + '+'
            if effectiveOpen {
                let centerShift = (plusOpenOffsetX - leftOuterSpan) * 0.5
                let bridgeHeight: CGFloat = hasVisiblePendingInWings ? (avatarSize + 58) : (avatarSize + 28)
                Color.clear
                    .frame(width: bridgeWidth, height: bridgeHeight)
                    .offset(x: centerShift, y: hasVisiblePendingInWings ? 15 : 0)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        isBridgeHovered = hovering
                        evaluateHoverState()
                    }
            }

            // Left Wing Slots (accepted friends inner, pending invites outer)
            ForEach(Array(wingSlots.left.enumerated()), id: \.element.id) { index, slot in
                let targetX = -(innerGapFromAvatar + CGFloat(index) * wingStep)
                wingSlotView(slot: slot, targetX: targetX)
                    .zIndex(Double(6 - index))
            }

            // Right Wing Slots (accepted friends inner, pending invites outer)
            ForEach(Array(wingSlots.right.enumerated()), id: \.element.id) { index, slot in
                let targetX = innerGapFromAvatar + CGFloat(index) * wingStep
                wingSlotView(slot: slot, targetX: targetX)
                    .zIndex(Double(6 - index))
            }

            // Outer-Right '+' Connect Circle (36×36pt with 30% -> 100% partial rim stroke)
            plusButton
                .offset(x: effectiveOpen ? plusOpenOffsetX : 0)
                .scaleEffect(effectiveOpen ? 1.0 : 0.72)
                .opacity(effectiveOpen ? 1.0 : 0.0)
                .allowsHitTesting(effectiveOpen)
                .zIndex(4)
                .popover(isPresented: $showsConnectPopover, arrowEdge: .bottom) {
                    HollowConnectPopover(
                        store: store,
                        onClose: {
                            showsConnectPopover = false
                            evaluateHoverState()
                        }
                    )
                    .taskatyPalette(palette)
                    .taskatyLanguage(language)
                }

            // Locked Dead-Center Frameless User Avatar (52×52pt — NEVER shifts horizontally)
            Button {
                showsConnectPopover = false
                selectedFriendPopoverId = nil
                onOpenProfile()
            } label: {
                ZStack {
                    ProfileAvatarView(
                        store: store,
                        size: avatarSize,
                        isActive: true,
                        emitterAlignment: UnitPoint(x: 0.5, y: 0.25),
                        showsFrame: false
                    )

                    // Minimal crisp 9×9pt red circle dot when 1+ pending invites exist
                    // Top-right in LTR, mirrored to top-left in Arabic RTL.
                    if !pendingInvites.isEmpty {
                        Circle()
                            .fill(Color(red: 1.0, green: 0.27, blue: 0.23))
                            .frame(width: 9, height: 9)
                            .overlay {
                                Circle()
                                    .stroke(palette.canvas, lineWidth: 2)
                            }
                            .offset(x: language.isRTL ? -18 : 18, y: -18)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: avatarSize, height: avatarSize)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isAvatarHovered = hovering
                evaluateHoverState()
            }
            .help(
                pendingInvites.isEmpty
                    ? l10n.profile
                    : l10n.pendingInvitesAccessibility(pendingInvites.count)
            )
            .accessibilityLabel(
                pendingInvites.isEmpty
                    ? l10n.profile
                    : "\(l10n.profile), \(l10n.pendingInvitesAccessibility(pendingInvites.count))"
            )
            .zIndex(10)
        }
        .frame(width: avatarSize, height: avatarSize)
        .environment(\.layoutDirection, .leftToRight)
        .animation(.spring(response: 0.36, dampingFraction: 0.80), value: effectiveOpen)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: pendingInvites.count)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: store.socialState.friends.count)
        .animation(.spring(response: 0.40, dampingFraction: 0.84), value: effectivePlusHover)
        .onChange(of: showsConnectPopover) { _, shown in
            if !shown { isPlusHovered = false }
            evaluateHoverState()
        }
        .onChange(of: selectedFriendPopoverId) { _, _ in
            evaluateHoverState()
        }
        .onDisappear {
            closeWorkItem?.cancel()
            closeWorkItem = nil
            isAvatarHovered = false
            isBridgeHovered = false
            isPlusHovered = false
            hoveredFriendId = nil
            hoveredPendingId = nil
            hoveredPendingActionKey = nil
            showsConnectPopover = false
            selectedFriendPopoverId = nil
            isOpen = false
        }
    }

    @ViewBuilder
    private func wingSlotView(slot: SocialWingSlot, targetX: CGFloat) -> some View {
        switch slot {
        case .friend(let friend):
            friendWingCircle(friend: friend, targetX: targetX)
        case .pendingInvite(let invite):
            pendingInviteWingCircle(invite: invite, targetX: targetX)
        }
    }

    private func cadenceDisplayLabel(_ cadence: SocialReportCadence) -> String {
        switch cadence {
        case .none: return l10n.offShort
        case .daily: return l10n.dailyAutoShort
        case .weekly: return l10n.weeklyShort
        case .monthly: return l10n.monthlyShort
        }
    }

    // MARK: - Pending Invite Wing Circle (`36×36pt` Dashed Halo + `?` Badge + Inline `✓`/`✕`)

    private func pendingInviteWingCircle(invite: PendingFriendInvite, targetX: CGFloat) -> some View {
        let isHovered = hoveredPendingId == invite.id
        let acceptKey = "accept-\(invite.id.uuidString)"
        let declineKey = "decline-\(invite.id.uuidString)"
        let isAcceptHovered = hoveredPendingActionKey == acceptKey
        let isDeclineHovered = hoveredPendingActionKey == declineKey

        let dashedHaloColor: Color = {
            if isHovered {
                return palette.lightCore.opacity(0.85)
            }
            return palette.lightCore.opacity(palette.isDark ? 0.56 : 0.60)
        }()

        return ZStack {
            // Dashed halo ring + circular photo + subtle '?' pending micro-badge
            ZStack {
                Circle()
                    .strokeBorder(
                        dashedHaloColor,
                        style: StrokeStyle(lineWidth: 1.25, dash: [3, 3])
                    )
                    .frame(width: wingSize + 6, height: wingSize + 6)

                PeerCircleAvatar(
                    displayName: invite.displayName,
                    uCode: invite.uCode,
                    avatarData: invite.avatarData,
                    avatarHash: invite.avatarHash,
                    size: wingSize,
                    isHighlighted: isHovered
                )
                .opacity(isHovered ? 1.0 : 0.92)

                // Subtle "not yet added" '?' micro-badge at top-right corner
                ZStack {
                    Circle()
                        .fill(palette.panel)
                        .frame(width: 13, height: 13)
                        .overlay {
                            Circle()
                                .strokeBorder(palette.canvas, lineWidth: 1.6)
                        }
                        .overlay {
                            Circle()
                                .strokeBorder(palette.lightCore.opacity(0.55), lineWidth: 0.75)
                        }

                    Text("?")
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.lightCore)
                }
                .offset(x: 13, y: -13)
            }
            .scaleEffect(isHovered ? 1.06 : 1.0)
            .frame(width: wingSize + 6, height: wingSize + 6)
            .contentShape(Circle())
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    hoveredPendingId = hovering ? invite.id : (hoveredPendingId == invite.id ? nil : hoveredPendingId)
                }
                evaluateHoverState()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l10n.pendingFriendWhisper(invite.displayName, cadence: cadenceDisplayLabel(invite.requestedCadence)))

            // Crisp inline Accept (✓) & Decline (✕) circular micro-buttons neatly beneath this pending circle
            HStack(spacing: 4) {
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                        _ = store.acceptPendingInvite(id: invite.id)
                        if hoveredPendingId == invite.id { hoveredPendingId = nil }
                        hoveredPendingActionKey = nil
                    }
                    evaluateHoverState()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(palette.checkGlyphChecked)
                        .frame(width: 19, height: 19)
                        .background {
                            Circle()
                                .fill(palette.checkFillChecked)
                        }
                        .shadow(color: Color.black.opacity(palette.isDark ? 0.36 : 0.14), radius: 4, y: 1.5)
                        .scaleEffect(isAcceptHovered ? 1.10 : 1.0)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(TaskatyMetrics.easeHover) {
                        hoveredPendingActionKey = hovering ? acceptKey : (hoveredPendingActionKey == acceptKey ? nil : hoveredPendingActionKey)
                    }
                    evaluateHoverState()
                }
                .help(l10n.acceptInvite)
                .accessibilityLabel(l10n.acceptInvite)

                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        store.declinePendingInvite(id: invite.id)
                        if hoveredPendingId == invite.id { hoveredPendingId = nil }
                        hoveredPendingActionKey = nil
                    }
                    evaluateHoverState()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(isDeclineHovered ? palette.danger : palette.textSecondary)
                        .frame(width: 19, height: 19)
                        .background {
                            Circle()
                                .fill(palette.panel.opacity(0.96))
                        }
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    isDeclineHovered ? palette.danger.opacity(0.55) : palette.hairlineStrong,
                                    lineWidth: 0.85
                                )
                        }
                        .shadow(color: Color.black.opacity(palette.isDark ? 0.36 : 0.10), radius: 4, y: 1.5)
                        .scaleEffect(isDeclineHovered ? 1.10 : 1.0)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(TaskatyMetrics.easeHover) {
                        hoveredPendingActionKey = hovering ? declineKey : (hoveredPendingActionKey == declineKey ? nil : hoveredPendingActionKey)
                    }
                    evaluateHoverState()
                }
                .help(l10n.declineInvite)
                .accessibilityLabel(l10n.declineInvite)
            }
            .offset(y: wingSize * 0.5 + 15)
            .allowsHitTesting(effectiveOpen)

            // Whisper micro-pill ABOVE circle on hover so it never collides with ✓ / ✕ below
            if isHovered || isAcceptHovered || isDeclineHovered {
                Text(l10n.pendingFriendWhisper(invite.displayName, cadence: cadenceDisplayLabel(invite.requestedCadence)))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background {
                        Capsule(style: .continuous)
                            .fill(palette.panel.opacity(0.96))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                            }
                    }
                    .shadow(color: Color.black.opacity(palette.isDark ? 0.45 : 0.12), radius: 6, y: 3)
                    .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
                    .offset(y: -(wingSize * 0.5 + 18))
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .offset(x: effectiveOpen ? targetX : 0)
        .scaleEffect(effectiveOpen ? 1.0 : 0.70)
        .opacity(effectiveOpen ? 1.0 : 0.0)
        .allowsHitTesting(effectiveOpen)
    }

    // MARK: - Friend Wing Circle (`36×36pt` Real Circular Photo / Monogram + Private Reaction Dot)

    private func friendWingCircle(friend: SocialFriend, targetX: CGFloat) -> some View {
        let isHovered = hoveredFriendId == friend.id
        let isPopoverOpen = selectedFriendPopoverId == friend.id
        let isPopoverPresented = Binding<Bool>(
            get: { selectedFriendPopoverId == friend.id },
            set: { presented in
                if presented {
                    showsConnectPopover = false
                    selectedFriendPopoverId = friend.id
                } else if selectedFriendPopoverId == friend.id {
                    selectedFriendPopoverId = nil
                }
            }
        )

        return ZStack {
            Button {
                showsConnectPopover = false
                selectedFriendPopoverId = isPopoverOpen ? nil : friend.id
            } label: {
                ZStack(alignment: .topTrailing) {
                    PeerCircleAvatar(
                        displayName: friend.displayName,
                        uCode: friend.uCode,
                        avatarData: friend.avatarData,
                        avatarHash: friend.avatarHash,
                        size: wingSize,
                        isHighlighted: isHovered || isPopoverOpen
                    )

                    // Subtle private 1:1 incoming reaction dot (visible strictly to you)
                    if friend.friendReactionToMe != nil {
                        Circle()
                            .fill(palette.lightCore)
                            .frame(width: 7, height: 7)
                            .overlay {
                                Circle().strokeBorder(palette.canvas, lineWidth: 1.5)
                            }
                            .offset(x: 1, y: -1)
                    }
                }
                .scaleEffect(isHovered || isPopoverOpen ? 1.09 : 1.0)
                .frame(width: wingSize, height: wingSize)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    hoveredFriendId = hovering ? friend.id : (hoveredFriendId == friend.id ? nil : hoveredFriendId)
                }
                evaluateHoverState()
            }
            .accessibilityLabel("\(friend.displayName), \(friend.completedToday) of \(friend.totalToday)")
            .popover(isPresented: isPopoverPresented, arrowEdge: .bottom) {
                if let liveFriend = store.socialState.friends.first(where: { $0.id == friend.id }) {
                    BalancedWingsFriendPopover(
                        friend: liveFriend,
                        store: store,
                        onClose: {
                            selectedFriendPopoverId = nil
                            evaluateHoverState()
                        }
                    )
                    .taskatyPalette(palette)
                    .taskatyLanguage(language)
                }
            }

            // Whisper micro-pill beneath hovered friend circle ("Maya · 4/5")
            if isHovered && !isPopoverOpen {
                Text("\(friend.displayName) · \(friend.completedToday)/\(friend.totalToday)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background {
                        Capsule(style: .continuous)
                            .fill(palette.panel.opacity(0.96))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                            }
                    }
                    .shadow(color: Color.black.opacity(palette.isDark ? 0.45 : 0.12), radius: 6, y: 3)
                    .offset(y: wingSize * 0.5 + 14)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .offset(x: effectiveOpen ? targetX : 0)
        .scaleEffect(effectiveOpen ? 1.0 : 0.70)
        .opacity(effectiveOpen ? 1.0 : 0.0)
        .allowsHitTesting(effectiveOpen)
    }

    // MARK: - Outer-Right '+' Circle (`30% → 100%` Partial Rim)

    private var plusButton: some View {
        Button {
            selectedFriendPopoverId = nil
            showsConnectPopover.toggle()
        } label: {
            ZStack {
                Circle()
                    .fill(plusBackground)
                    .shadow(
                        color: primaryShadowColor,
                        radius: effectivePlusHover ? 12 : 0,
                        x: 0,
                        y: effectivePlusHover ? 6 : 0
                    )
                    .shadow(
                        color: effectivePlusHover ? Color.black.opacity(palette.isDark ? 0.45 : 0.10) : .clear,
                        radius: effectivePlusHover ? 5 : 0,
                        x: 0,
                        y: effectivePlusHover ? 3 : 0
                    )

                // Soft feathered Luminous Crescent arc (30% -> 100%)
                Circle()
                    .trim(from: 0, to: effectivePlusHover ? 1.0 : 0.18)
                    .stroke(
                        plusEdgeColor.opacity(effectivePlusHover ? 0.18 : 0.30),
                        style: StrokeStyle(lineWidth: 2.6, lineCap: .round)
                    )
                    .padding(0.75)
                    .rotationEffect(.degrees(effectivePlusHover ? -45 : 102.6))

                // Crisp primary 30% -> 100% rim unfolding symmetrically
                Circle()
                    .trim(from: 0, to: effectivePlusHover ? 1.0 : 0.30)
                    .stroke(
                        plusEdgeColor,
                        style: StrokeStyle(lineWidth: effectivePlusHover ? 1.3 : 1.15, lineCap: .round)
                    )
                    .padding(0.75)
                    .rotationEffect(.degrees(effectivePlusHover ? -45 : 81))

                Image(systemName: "plus")
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(plusGlyphColor)
                    .scaleEffect(effectivePlusHover ? 1.08 : 1.0)
            }
            .frame(width: wingSize, height: wingSize)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isPlusHovered = hovering
            evaluateHoverState()
        }
        .help(l10n.connectTitle)
        .accessibilityLabel(l10n.connectTitle)
    }

    // MARK: - Unified 180ms Grace Hover State Machine

    private func evaluateHoverState() {
        let wantsOpen = isAvatarHovered
            || isBridgeHovered
            || isPlusHovered
            || hoveredFriendId != nil
            || hoveredPendingId != nil
            || hoveredPendingActionKey != nil
            || showsConnectPopover
            || selectedFriendPopoverId != nil

        if wantsOpen {
            closeWorkItem?.cancel()
            closeWorkItem = nil
            if !isOpen {
                isOpen = true
            }
        } else {
            closeWorkItem?.cancel()
            let work = DispatchWorkItem {
                self.closeWorkItem = nil
                let stillWants = self.isAvatarHovered
                    || self.isBridgeHovered
                    || self.isPlusHovered
                    || self.hoveredFriendId != nil
                    || self.hoveredPendingId != nil
                    || self.hoveredPendingActionKey != nil
                    || self.showsConnectPopover
                    || self.selectedFriendPopoverId != nil
                guard !stillWants else { return }
                self.isOpen = false
                self.isPlusHovered = false
                self.hoveredFriendId = nil
                self.hoveredPendingId = nil
                self.hoveredPendingActionKey = nil
            }
            closeWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
        }
    }
}

// MARK: - Peer Circular Photo / Monogram Avatar (Verified `PeerAvatarCodec`, Zero Green)

struct PeerCircleAvatar: View {
    @Environment(\.taskatyPalette) private var palette

    let displayName: String
    let uCode: String
    let avatarData: Data?
    let avatarHash: String?
    let size: CGFloat
    var isHighlighted: Bool = false

    private var initials: String {
        let parts = displayName
            .split(whereSeparator: { $0.isWhitespace })
            .prefix(2)
        if parts.isEmpty {
            return String(uCode.suffix(2))
        }
        if parts.count == 1 {
            return String(parts[0].prefix(1)).uppercased()
        }
        return parts.map { String($0.prefix(1)).uppercased() }.joined()
    }

    private var fillColors: [Color] {
        let slot = abs(uCode.hashValue) % 3
        if palette.isDark {
            switch palette.accentLight {
            case .antho:
                return slot == 0
                    ? [Color(hex: 0x3A2D28), Color(hex: 0x261E1B)]
                    : (slot == 1
                       ? [Color(hex: 0x2E2A26), Color(hex: 0x1F1C1A)]
                       : [Color(hex: 0x332924), Color(hex: 0x221C19)])
            case .iceBlue:
                return slot == 0
                    ? [Color(hex: 0x1F2D3D), Color(hex: 0x141D28)]
                    : (slot == 1
                       ? [Color(hex: 0x222933), Color(hex: 0x161B22)]
                       : [Color(hex: 0x1C2734), Color(hex: 0x121922)])
            case .white:
                return slot == 0
                    ? [Color(hex: 0x2B2B30), Color(hex: 0x1B1B1F)]
                    : (slot == 1
                       ? [Color(hex: 0x242429), Color(hex: 0x17171B)]
                       : [Color(hex: 0x2F2F34), Color(hex: 0x1E1E22)])
            }
        } else {
            switch palette.accentLight {
            case .antho:
                return slot == 0
                    ? [Color(hex: 0xEBD8CE), Color(hex: 0xDFC7BC)]
                    : [Color(hex: 0xEAE4DB), Color(hex: 0xDFD7CA)]
            case .iceBlue:
                return slot == 0
                    ? [Color(hex: 0xDCE7F2), Color(hex: 0xCADAE9)]
                    : [Color(hex: 0xE5EAEF), Color(hex: 0xD7DFE7)]
            case .white:
                return slot == 0
                    ? [Color(hex: 0xE6E2DA), Color(hex: 0xD9D3C9)]
                    : [Color(hex: 0xEBE7E0), Color(hex: 0xDDD7CE)]
            }
        }
    }

    var body: some View {
        ZStack {
            if let nsImage = PeerAvatarImageCache.shared.image(for: avatarData, expectedHash: avatarHash) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Circle()
                    .fill(LinearGradient(colors: fillColors, startPoint: .top, endPoint: .bottom))

                Text(initials)
                    .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
            }

            if isHighlighted {
                Circle()
                    .strokeBorder(palette.lightCore.opacity(0.72), lineWidth: 1.25)
            }
        }
        .frame(width: size, height: size)
        .shadow(
            color: isHighlighted
                ? (palette.isDark ? palette.lightBloom.opacity(0.28) : Color.black.opacity(0.16))
                : Color.black.opacity(palette.isDark ? 0.30 : 0.09),
            radius: isHighlighted ? 8 : 3,
            y: isHighlighted ? 4 : 1
        )
    }
}

// MARK: - Balanced Wings Friend Popover (Strict Private 1:1 Reaction Isolation)

struct BalancedWingsFriendPopover: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    let friend: SocialFriend
    let store: TaskStore
    let onClose: () -> Void

    @ViewState private var snapshotJustSent = false
    @ViewState private var sentNudge: SocialNudgeKind?
    @ViewState private var feedbackGeneration = 0

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    private var progressFraction: Double {
        guard friend.totalToday > 0 else { return 0 }
        return min(max(Double(friend.completedToday) / Double(friend.totalToday), 0), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 1. Header: Real Circular Photo / Monogram + Name + uCode + Active Today
            HStack(spacing: 11) {
                PeerCircleAvatar(
                    displayName: friend.displayName,
                    uCode: friend.uCode,
                    avatarData: friend.avatarData,
                    avatarHash: friend.avatarHash,
                    size: 38,
                    isHighlighted: false
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(friend.displayName)
                        .font(TaskatyTypography.taskTitleMedium)
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(friend.uCode)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(palette.textTertiary)
                            .environment(\.layoutDirection, .leftToRight)

                        Circle()
                            .fill(palette.textMuted)
                            .frame(width: 2.5, height: 2.5)

                        Text("\(l10n.activeToday)")
                            .font(TaskatyTypography.micro)
                            .foregroundStyle(palette.textSecondary)
                    }
                }

                Spacer(minLength: 4)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.textTertiary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(palette.interactive.opacity(0.6)))
                }
                .buttonStyle(.plain)
            }

            // Active today progress bar
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(l10n.todayWord)
                        .font(TaskatyTypography.micro)
                        .foregroundStyle(palette.textTertiary)
                    Spacer()
                    Text("\(friend.completedToday) / \(friend.totalToday)")
                        .font(TaskatyTypography.numericSmall.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(palette.ringTrack)
                            .frame(height: 4)
                        Capsule(style: .continuous)
                            .fill(palette.ringActive)
                            .frame(width: max(progressFraction > 0 ? 4 : 0, proxy.size.width * CGFloat(progressFraction)), height: 4)
                    }
                }
                .frame(height: 4)
            }

            // 2. 1-Tap Share Snapshot
            Button {
                store.sendTaskSnapshot(toFriendId: friend.id)
                snapshotJustSent = true
                feedbackGeneration &+= 1
                let gen = feedbackGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                    if feedbackGeneration == gen {
                        snapshotJustSent = false
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: snapshotJustSent ? "checkmark" : "paperplane")
                        .font(.system(size: 11, weight: .semibold))
                    Text(snapshotJustSent ? l10n.snapshotSent : l10n.shareSnapshot)
                        .font(TaskatyTypography.caption.weight(.semibold))
                }
                .foregroundStyle(palette.checkGlyphChecked)
                .frame(maxWidth: .infinity)
                .frame(height: 31)
                .background {
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .fill(palette.checkFillChecked)
                }
            }
            .buttonStyle(.plain)

            // 3. Report Cadence Picker
            HStack(spacing: 3) {
                ForEach(SocialReportCadence.allCases, id: \.self) { cadence in
                    let isSelected = friend.reportCadence == cadence
                    Button {
                        withAnimation(TaskatyMetrics.springSnappy) {
                            store.updateFriendReportCadence(
                                cadence,
                                includeTaskTitles: friend.includeTaskTitles,
                                forFriendId: friend.id
                            )
                        }
                    } label: {
                        Text(cadenceLabel(cadence))
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(palette.cardElevated)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                                        }
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background {
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(palette.card)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(palette.hairline, lineWidth: 0.75)
            }

            // 4. 3 Pre-made Nudge Chips
            VStack(spacing: 5) {
                ForEach(SocialNudgeKind.allCases) { kind in
                    let isSent = sentNudge == kind
                    Button {
                        store.sendNudge(kind, toFriendId: friend.id)
                        sentNudge = kind
                        feedbackGeneration &+= 1
                        let gen = feedbackGeneration
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                            if feedbackGeneration == gen {
                                sentNudge = nil
                            }
                        }
                    } label: {
                        HStack {
                            Text(nudgeLabel(kind))
                                .font(TaskatyTypography.caption)
                                .foregroundStyle(palette.textPrimary)
                            Spacer()
                            Text(isSent ? l10n.nudgeSent : "↗")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(isSent ? palette.lightCore : palette.textTertiary)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSent ? palette.activeNavTint : palette.interactive.opacity(0.45))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isSent ? palette.lightCore.opacity(0.40) : palette.hairline, lineWidth: 0.75)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            // 5. Strict Private 1:1 Emoji Reactions (ZERO aggregate counts, ZERO cross-friend leakage)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    ForEach(SocialEmojiReaction.allCases) { reaction in
                        let isMine = friend.myReactionToFriend == reaction
                        Button {
                            withAnimation(TaskatyMetrics.springSnappy) {
                                store.setMyReaction(reaction, forFriendId: friend.id)
                            }
                        } label: {
                            Text(reaction.emoji)
                                .font(.system(size: 14))
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isMine ? palette.activeNavTint : palette.card)
                                }
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(
                                            isMine ? palette.lightCore.opacity(0.65) : palette.hairline,
                                            lineWidth: isMine ? 1.0 : 0.75
                                        )
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(reaction.emoji)
                    }
                }

                if let incoming = friend.friendReactionToMe {
                    Text(l10n.friendReactedLabel(friend.displayName, incoming.emoji))
                        .font(TaskatyTypography.micro.weight(.medium))
                        .foregroundStyle(palette.textPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background {
                            Capsule(style: .continuous)
                                .fill(palette.interactive.opacity(0.75))
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                                }
                        }
                }

                HStack {
                    Text(l10n.privateReactionHint)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(palette.textTertiary)

                    Spacer()

                    Button(l10n.removeFriend) {
                        let idToRemove = friend.id
                        onClose()
                        DispatchQueue.main.async {
                            store.removeSocialFriend(id: idToRemove)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.danger.opacity(0.88))
                }
            }
        }
        .padding(14)
        .frame(width: 288)
        .background(palette.panel)
    }

    private func cadenceLabel(_ cadence: SocialReportCadence) -> String {
        switch cadence {
        case .none: return l10n.offShort
        case .daily: return l10n.dailyAutoShort
        case .weekly: return l10n.weeklyShort
        case .monthly: return l10n.monthlyShort
        }
    }

    private func nudgeLabel(_ kind: SocialNudgeKind) -> String {
        switch kind {
        case .whatsOnToday: return l10n.nudgeWhatsOnToday
        case .rootingForYou: return l10n.nudgeRootingForYou
        case .quickCheckIn: return l10n.nudgeQuickCheckIn
        }
    }
}

// MARK: - Hollow-to-Color Connect & uCode Popover

struct HollowConnectPopover: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    let store: TaskStore
    let onClose: () -> Void

    @ViewState private var isConnectHovered = false
    @ViewState private var isLaunchingAuth = false
    @ViewState private var codeInput = ""
    @ViewState private var nicknameInput = ""
    @ViewState private var feedbackText: String?
    @ViewState private var feedbackIsError = false
    @ViewState private var copiedMine = false
    @ViewState private var copyGeneration = 0

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    private var activeMode: SocialConnectionMode {
        store.socialState.connectionMode
    }

    private var provisionStep: CloudflareProvisionStep {
        store.cloudflareProvisionStep
    }

    private var isProvisioningActive: Bool {
        provisionStep == .authorizing
            || provisionStep == .provisioning
            || provisionStep == .revokingToken
            || isLaunchingAuth
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(l10n.connectTitle)
                    .font(TaskatyTypography.taskTitleMedium)
                    .foregroundStyle(palette.textPrimary)

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.textTertiary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(palette.interactive.opacity(0.6)))
                }
                .buttonStyle(.plain)
            }

            if activeMode == .cloudflare {
                connectedStatusCard
            } else {
                connectCloudflareCard
            }

            if isProvisioningActive || provisionStep == .connected {
                provisioningRail
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            VStack(spacing: 7) {
                HStack(spacing: 7) {
                    TextField(l10n.iCodePlaceholder, text: $codeInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.textPrimary)
                        .environment(\.layoutDirection, .leftToRight)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background {
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .fill(palette.card)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                        }
                        .onChange(of: codeInput) { _, newValue in
                            let cleaned = TaskTextSanitizer.stripControlAndBiDi(
                                newValue,
                                maxLength: TaskTextSanitizer.maxICodeInputLength
                            ).uppercased()
                            if cleaned != newValue {
                                codeInput = cleaned
                            }
                        }
                        .onSubmit { submitAddFriend() }

                    Button(l10n.addShort) {
                        submitAddFriend()
                    }
                    .buttonStyle(.plain)
                    .font(TaskatyTypography.caption.weight(.semibold))
                    .foregroundStyle(palette.checkGlyphChecked)
                    .padding(.horizontal, 13)
                    .frame(height: 32)
                    .background {
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            .fill(palette.checkFillChecked)
                    }
                }

                TextField(l10n.isArabic ? "اسم اختياري" : "Optional nickname", text: $nicknameInput)
                    .textFieldStyle(.plain)
                    .font(TaskatyTypography.caption)
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(palette.card.opacity(0.65))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(palette.hairline, lineWidth: 0.75)
                    }
                    .onChange(of: nicknameInput) { _, newValue in
                        let cleaned = TaskTextSanitizer.stripControlAndBiDi(
                            newValue,
                            maxLength: SocialFriend.maxDisplayNameLength
                        )
                        if cleaned != newValue {
                            nicknameInput = cleaned
                        }
                    }
                    .onSubmit { submitAddFriend() }

                if let feedbackText {
                    Text(feedbackText)
                        .font(TaskatyTypography.micro)
                        .foregroundStyle(feedbackIsError ? palette.danger : palette.textSecondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.yourUCodeShort)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.textTertiary)
                        .textCase(.uppercase)

                    Text(store.settings.userICode)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.textPrimary)
                        .environment(\.layoutDirection, .leftToRight)
                }

                Spacer()

                Button {
                    _ = store.rotateUserICode()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(palette.interactive.opacity(0.7))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(palette.hairline, lineWidth: 0.75)
                        }
                }
                .buttonStyle(.plain)
                .help(l10n.rotateCode)
                .accessibilityLabel(l10n.rotateCode)

                Button(copiedMine ? l10n.copied : l10n.copy) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.settings.userICode, forType: .string)
                    copiedMine = true
                    copyGeneration &+= 1
                    let gen = copyGeneration
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        if copyGeneration == gen {
                            copiedMine = false
                        }
                    }
                }
                .buttonStyle(.plain)
                .font(TaskatyTypography.micro.weight(.medium))
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(palette.interactive)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                }
            }
        }
        .padding(14)
        .frame(width: 332)
        .background(palette.panel)
        .animation(TaskatyMetrics.springSnappy, value: activeMode)
        .animation(TaskatyMetrics.springSnappy, value: provisionStep)
    }

    // MARK: - Single 1-Click Connect Cloudflare Button (Zero Friend Hub / Private Key / URL clutter)

    private var connectCloudflareCard: some View {
        VStack(spacing: 7) {
            Button(action: startCloudflareConnect) {
                HStack(spacing: 10) {
                    ZStack {
                        if isConnectHovered || isProvisioningActive {
                            Circle()
                                .fill(palette.lightBloom.opacity(palette.isDark ? 0.24 : 0.14))
                                .frame(width: 30, height: 30)
                                .blur(radius: 3.5)
                        }

                        Image(systemName: (isConnectHovered || isProvisioningActive) ? "cloud.fill" : "cloud")
                            .font(.system(size: 16, weight: (isConnectHovered || isProvisioningActive) ? .semibold : .light))
                            .foregroundStyle((isConnectHovered || isProvisioningActive) ? palette.lightCore : palette.textSecondary)
                    }
                    .frame(width: 24, height: 24)

                    Text(l10n.connectCloudflareButton)
                        .font(TaskatyTypography.taskTitleMedium)
                        .foregroundStyle(palette.textPrimary)

                    Spacer()

                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isConnectHovered ? palette.lightCore : palette.textTertiary)
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .frame(maxWidth: .infinity)
                .background {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            isConnectHovered
                                ? palette.activeNavTint
                                : (palette.isDark ? Color.white.opacity(0.03) : Color.black.opacity(0.02))
                        )
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            isConnectHovered ? palette.lightCore.opacity(0.62) : palette.hairlineStrong,
                            lineWidth: isConnectHovered ? 1.1 : 0.85
                        )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isProvisioningActive)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    isConnectHovered = hovering
                }
            }

            Text(l10n.cloudflareFreeAutoNote)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(palette.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)
        }
    }

    private var connectedStatusCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(palette.lightBloom.opacity(palette.isDark ? 0.22 : 0.14))
                        .frame(width: 24, height: 24)
                        .blur(radius: 3)

                    Image(systemName: "cloud.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.lightCore)
                }
                .frame(width: 20, height: 20)

                Text(l10n.cloudflareConnectedStatus)
                    .font(TaskatyTypography.caption.weight(.semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Button(l10n.disconnectShort) {
                    withAnimation(TaskatyMetrics.springSnappy) {
                        store.disconnectCloudflare()
                        feedbackText = nil
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .padding(.horizontal, 9)
                .frame(height: 23)
                .background {
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(palette.interactive.opacity(0.65))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                }
            }

            Text(l10n.cloudflareZeroStandingNote)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(palette.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.activeNavTint)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(palette.lightCore.opacity(0.45), lineWidth: 0.9)
        }
    }

    private var provisioningRail: some View {
        HStack(spacing: 4) {
            railStep(
                l10n.stepAuthorizing,
                active: provisionStep == .authorizing || isLaunchingAuth,
                completed: provisionStep == .provisioning || provisionStep == .revokingToken || provisionStep == .connected
            )
            Text("→").font(.system(size: 8)).foregroundStyle(palette.textMuted)
            railStep(
                l10n.stepSettingUp,
                active: provisionStep == .provisioning,
                completed: provisionStep == .revokingToken || provisionStep == .connected
            )
            Text("→").font(.system(size: 8)).foregroundStyle(palette.textMuted)
            railStep(
                l10n.stepRevokingAccess,
                active: provisionStep == .revokingToken,
                completed: provisionStep == .connected
            )
            Text("→").font(.system(size: 8)).foregroundStyle(palette.textMuted)
            railStep(
                l10n.stepConnectedFree,
                active: provisionStep == .connected,
                completed: false
            )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.card)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 0.75)
        }
    }

    private func railStep(_ title: String, active: Bool, completed: Bool) -> some View {
        Text(title)
            .font(.system(size: 8.5, weight: active || completed ? .semibold : .regular))
            .foregroundStyle(active ? palette.lightCore : (completed ? palette.textPrimary : palette.textTertiary))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private func startCloudflareConnect() {
        isLaunchingAuth = true
        feedbackText = nil
        CloudflareAuthSession.shared.startConnect(store: store) { outcome in
            isLaunchingAuth = false
            switch outcome {
            case .success:
                feedbackIsError = false
            case .failure(let error):
                feedbackIsError = true
                feedbackText = error.message
            }
        }
    }

    private func submitAddFriend() {
        let sanitized = TaskTextSanitizer.sanitizeICodeInput(codeInput)
        codeInput = sanitized
        let nick = TaskTextSanitizer.sanitizeTitle(nicknameInput, maxLength: SocialFriend.maxDisplayNameLength)

        switch store.addSocialFriend(uCode: sanitized, displayName: nick) {
        case .success(let friend):
            feedbackIsError = false
            feedbackText = l10n.friendAddedNotice(friend.displayName)
            codeInput = ""
            nicknameInput = ""
        case .failure(let error):
            feedbackIsError = true
            switch error {
            case .invalidCode:
                feedbackText = l10n.invalidICodeError
            case .selfInvite:
                feedbackText = l10n.selfInviteError
            case .duplicate:
                feedbackText = l10n.duplicateFriendError
            case .circleFull:
                feedbackText = l10n.circleFullError
            }
        }
    }
}
