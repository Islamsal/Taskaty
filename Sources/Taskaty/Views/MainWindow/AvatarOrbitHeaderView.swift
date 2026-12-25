import AppKit
import SwiftUI
import TaskatyCore

// MARK: - Top-Center Frameless Avatar + Emergent Right-Side "+" (Luminous Crescent)

/// Minimal top-center user avatar with zero surrounding frame or border.
/// On hover, a matching `52×52pt` `+` button glides out to the **right** side
/// while the avatar stays **locked dead-center** (zero horizontal drift, zero connector arrows).
///
/// Choreography:
/// 1. `+` glides out from behind the avatar (`offset(x: 0 → 66)`).
/// 2. On arrival (~0.21s), a near-background circular fill and a **30% edge arc**
///    centered between the lower edge (6 o'clock) and the profile photo side (9 o'clock)
///    fade in smoothly.
/// 3. Hovering directly on `+` unfolds the arc bidirectionally **30% → 100%** and
///    blooms a soft shadow pool beneath the circle fitting the active theme & light style.
public struct AvatarOrbitHeaderView: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let store: TaskStore
    public let onOpenProfile: () -> Void
    public let forceOpenForSnapshot: Bool
    public let forcePlusHoverForSnapshot: Bool

    private let avatarSize: CGFloat = 52
    private let plusGap: CGFloat = 14

    @ViewState private var isOpen = false
    @ViewState private var hasArrived = false
    @ViewState private var isPlusHovered = false
    @ViewState private var isAvatarHovered = false
    @ViewState private var isBridgeHovered = false
    @ViewState private var showsICodePopover = false
    @ViewState private var closeWorkItem: DispatchWorkItem?
    @ViewState private var arriveWorkItem: DispatchWorkItem?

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

    private var effectiveOpen: Bool {
        forceOpenForSnapshot || forcePlusHoverForSnapshot || isOpen || showsICodePopover
    }

    private var effectiveArrived: Bool {
        forceOpenForSnapshot || forcePlusHoverForSnapshot || hasArrived || showsICodePopover
    }

    private var effectivePlusHover: Bool {
        forcePlusHoverForSnapshot || isPlusHovered
    }

    // Near-canvas circular background & edge tones calibrated strictly to palette (zero green)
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
                return effectivePlusHover
                    ? Color.white.opacity(0.78)
                    : Color.white.opacity(0.28)
            case .iceBlue:
                return effectivePlusHover
                    ? Color(hex: 0x92D4FF).opacity(0.88)
                    : Color(hex: 0x86CEFF).opacity(0.30)
            case .antho:
                return effectivePlusHover
                    ? Color(hex: 0xD97757).opacity(0.88)
                    : Color(hex: 0xD97757).opacity(0.36)
            }
        } else {
            switch palette.accentLight {
            case .white:
                return effectivePlusHover
                    ? Color(hex: 0x1C1A18).opacity(0.72)
                    : Color(hex: 0x1C1A18).opacity(0.30)
            case .iceBlue:
                return effectivePlusHover
                    ? Color(hex: 0x2A6DA6).opacity(0.78)
                    : Color(hex: 0x2A6DA6).opacity(0.30)
            case .antho:
                return effectivePlusHover
                    ? Color(hex: 0xC15F3C).opacity(0.82)
                    : Color(hex: 0xC15F3C).opacity(0.34)
            }
        }
    }

    private var plusGlyphColor: Color {
        if palette.isDark {
            switch palette.accentLight {
            case .white:
                return effectivePlusHover ? .white : Color(hex: 0xF5F5F7).opacity(0.76)
            case .iceBlue:
                return effectivePlusHover ? Color(hex: 0xEAF7FF) : Color(hex: 0xDAF0FF).opacity(0.82)
            case .antho:
                return effectivePlusHover ? Color(hex: 0xF8D8CC) : Color(hex: 0xEFECE6)
            }
        } else {
            switch palette.accentLight {
            case .white:
                return effectivePlusHover ? Color(hex: 0x1C1A18) : Color(hex: 0x1C1A18).opacity(0.70)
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
            case .white:
                return Color(red: 0.95, green: 0.96, blue: 1.0).opacity(0.22)
            case .iceBlue:
                return Color(hex: 0x6BBFFF).opacity(0.34)
            case .antho:
                return Color(hex: 0xD97757).opacity(0.34)
            }
        } else {
            switch palette.accentLight {
            case .white:
                return Color(hex: 0x1C1A18).opacity(0.18)
            case .iceBlue:
                return Color(hex: 0x2A6DA6).opacity(0.26)
            case .antho:
                return Color(hex: 0xC15F3C).opacity(0.24)
            }
        }
    }

    private var contactShadowColor: Color {
        guard effectivePlusHover else { return .clear }
        if palette.isDark {
            return Color.black.opacity(0.58)
        } else {
            return Color(hex: 0x1C1A18).opacity(0.10)
        }
    }

    public var body: some View {
        // Keep internal geometry strictly LTR so '+' always emerges on the physical RIGHT
        // of the dead-center avatar with the 30% arc centered at 7:30 o'clock.
        ZStack(alignment: .center) {
            // Invisible seamless hover bridge covering avatar + gap + emerged '+' button
            if effectiveOpen {
                Color.clear
                    .frame(width: avatarSize + plusGap + avatarSize + 30, height: avatarSize + 20)
                    .offset(x: (plusGap + avatarSize) * 0.5)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        isBridgeHovered = hovering
                        evaluateHoverState()
                    }
            }

            // Emerged '+' circle — exact 1:1 height (52×52pt), starts behind dead-center avatar
            plusButton
                .offset(x: effectiveOpen ? (avatarSize + plusGap) : 0)
                .scaleEffect(effectiveOpen ? 1.0 : 0.76)
                .opacity(effectiveOpen ? 1.0 : 0.0)
                .allowsHitTesting(effectiveOpen)
                .zIndex(1)
                .popover(isPresented: $showsICodePopover, arrowEdge: .bottom) {
                    AddByICodePopover(
                        store: store,
                        onClose: {
                            showsICodePopover = false
                            evaluateHoverState()
                        }
                    )
                    .taskatyPalette(palette)
                    .taskatyLanguage(language)
                }

            // Frameless circular user photo — LOCKED dead-center, zero ring/border/shadow
            Button {
                showsICodePopover = false
                onOpenProfile()
            } label: {
                ProfileAvatarView(
                    store: store,
                    size: avatarSize,
                    isActive: true,
                    emitterAlignment: UnitPoint(x: 0.5, y: 0.25),
                    showsFrame: false
                )
                .frame(width: avatarSize, height: avatarSize)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isAvatarHovered = hovering
                evaluateHoverState()
            }
            .help(l10n.profile)
            .accessibilityLabel(l10n.profile)
            .zIndex(3)
        }
        .frame(width: avatarSize, height: avatarSize)
        .environment(\.layoutDirection, .leftToRight)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: effectiveOpen)
        .animation(.easeOut(duration: 0.22), value: effectiveArrived)
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: effectivePlusHover)
        .onChange(of: showsICodePopover) { _, shown in
            if !shown {
                isPlusHovered = false
            }
            evaluateHoverState()
        }
        .onDisappear {
            closeWorkItem?.cancel()
            closeWorkItem = nil
            arriveWorkItem?.cancel()
            arriveWorkItem = nil
            isAvatarHovered = false
            isPlusHovered = false
            isBridgeHovered = false
            showsICodePopover = false
            hasArrived = false
            isOpen = false
        }
    }

    private var plusButton: some View {
        Button {
            showsICodePopover.toggle()
        } label: {
            ZStack {
                // Phase 2: near-canvas circular disc (fades in AFTER '+' arrives)
                Circle()
                    .fill(plusBackground)
                    .scaleEffect(effectiveArrived ? 1.0 : 0.94)
                    .opacity(effectiveArrived ? 1.0 : 0.0)
                    // Sculpted soft shadow pool beneath circle on '+' hover
                    .shadow(
                        color: primaryShadowColor,
                        radius: effectivePlusHover ? 16 : 0,
                        x: 0,
                        y: effectivePlusHover ? 9 : 0
                    )
                    .shadow(
                        color: contactShadowColor,
                        radius: effectivePlusHover ? 7 : 0,
                        x: 0,
                        y: effectivePlusHover ? 5 : 0
                    )

                // Phase 2: feathered core arc (Luminous Crescent) centered at 7:30 o'clock (135°)
                Circle()
                    .trim(from: 0, to: effectivePlusHover ? 1.0 : 0.18)
                    .stroke(
                        plusEdgeColor.opacity(effectivePlusHover ? 0.18 : 0.30),
                        style: StrokeStyle(lineWidth: 3.0, lineCap: .round)
                    )
                    .padding(0.75)
                    .rotationEffect(.degrees(effectivePlusHover ? -45 : 102.6))
                    .opacity(effectiveArrived ? 1.0 : 0.0)

                // Phase 2: crisp primary 30% -> 100% rim unfolding symmetrically around 7:30 o'clock
                // 0° = 3 o'clock, 90° = 6 o'clock (bottom), 180° = 9 o'clock (profile photo side).
                // Rotating by 81° centers the 108° (30%) arc cleanly at 135° (7:30 o'clock).
                Circle()
                    .trim(from: 0, to: effectivePlusHover ? 1.0 : 0.30)
                    .stroke(
                        plusEdgeColor,
                        style: StrokeStyle(
                            lineWidth: effectivePlusHover ? 1.35 : 1.25,
                            lineCap: .round
                        )
                    )
                    .padding(0.75)
                    .rotationEffect(.degrees(effectivePlusHover ? -45 : 81))
                    .opacity(effectiveArrived ? 1.0 : 0.0)

                // Crisp centered '+' glyph
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(plusGlyphColor)
                    .rotationEffect(.degrees(effectiveOpen ? 0 : -45))
                    .scaleEffect(effectivePlusHover ? 1.06 : (effectiveOpen ? 1.0 : 0.84))
            }
            .frame(width: avatarSize, height: avatarSize)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isPlusHovered = hovering
            evaluateHoverState()
        }
        .help(l10n.addByICode)
        .accessibilityLabel(l10n.addByICode)
    }

    // MARK: - Coordinated Two-Phase Hover State Machine

    private func evaluateHoverState() {
        let wantsOpen = isAvatarHovered || isPlusHovered || isBridgeHovered || showsICodePopover
        if wantsOpen {
            closeWorkItem?.cancel()
            closeWorkItem = nil

            if !isOpen || (!hasArrived && arriveWorkItem == nil) {
                isOpen = true
                if !hasArrived {
                    arriveWorkItem?.cancel()
                    let work = DispatchWorkItem {
                        self.arriveWorkItem = nil
                        if self.isOpen || self.showsICodePopover {
                            withAnimation(.easeOut(duration: 0.24)) {
                                self.hasArrived = true
                            }
                        }
                    }
                    arriveWorkItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.21, execute: work)
                }
            }
        } else {
            arriveWorkItem?.cancel()
            arriveWorkItem = nil
            closeWorkItem?.cancel()
            let work = DispatchWorkItem {
                self.closeWorkItem = nil
                let stillWantsOpen = self.isAvatarHovered || self.isPlusHovered || self.isBridgeHovered || self.showsICodePopover
                guard !stillWantsOpen else { return }
                self.hasArrived = false
                self.isPlusHovered = false
                self.isOpen = false
            }
            closeWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
        }
    }
}

// MARK: - Add by iCode Popover

private struct AddByICodePopover: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    let store: TaskStore
    let onClose: () -> Void

    @ViewState private var codeInput = ""
    @ViewState private var feedbackText: String?
    @ViewState private var feedbackIsError = false
    @ViewState private var copiedMine = false
    @ViewState private var copyGeneration = 0

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(l10n.addByICode)
                    .font(TaskatyTypography.taskTitleMedium)
                    .foregroundStyle(palette.textPrimary)

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.textTertiary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(palette.interactive.opacity(0.6)))
                }
                .buttonStyle(.plain)
            }

            Text(l10n.addByICodeSubtitle)
                .font(TaskatyTypography.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                TextField(l10n.iCodePlaceholder, text: $codeInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.textPrimary)
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(palette.card)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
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
                    .onSubmit { submitInvite() }

                Button(l10n.send) {
                    submitInvite()
                }
                .buttonStyle(.plain)
                .font(TaskatyTypography.caption.weight(.semibold))
                .foregroundStyle(palette.checkGlyphChecked)
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(palette.checkFillChecked)
                }
            }

            if let feedbackText {
                Text(feedbackText)
                    .font(TaskatyTypography.micro)
                    .foregroundStyle(feedbackIsError ? palette.danger : palette.textSecondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.yourUniqueICode)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.textTertiary)
                        .textCase(.uppercase)

                    Text(store.settings.userICode)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.textPrimary)
                        .environment(\.layoutDirection, .leftToRight)
                }

                Spacer()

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
        .padding(16)
        .frame(width: 292)
        .background(palette.panel)
    }

    private func submitInvite() {
        let sanitized = TaskTextSanitizer.sanitizeICodeInput(codeInput)
        codeInput = sanitized

        if sanitized.isEmpty {
            feedbackIsError = true
            feedbackText = l10n.iCodeEmptyError
        } else if !TaskTextSanitizer.isValidICode(sanitized) {
            feedbackIsError = true
            feedbackText = l10n.isArabic
                ? "صيغة الرمز غير صالحة (مثال: TSK-8P4R-19)."
                : "Enter a valid iCode (e.g. TSK-8P4R-19)."
        } else if sanitized == store.settings.userICode.uppercased() {
            feedbackIsError = true
            feedbackText = l10n.isArabic
                ? "لا يمكنك إضافة رمز iCode الخاص بك."
                : "You can’t invite your own iCode."
        } else {
            feedbackIsError = false
            feedbackText = l10n.iCodeQueuedPreview(sanitized)
        }
    }
}
