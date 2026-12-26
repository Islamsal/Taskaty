import AppKit
import ImageIO
import SwiftUI
import TaskatyCore
import UniformTypeIdentifiers

// MARK: - Profile Details View (Personal Info Only)

/// Clean personal profile page opened by clicking the top-center circular avatar.
/// Keeps app settings cleanly separated inside the sidebar's `Settings` page.
public struct ProfileDetailsView: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let store: TaskStore
    public let onOpenSettings: () -> Void

    @ViewState private var displayNameDraft: String
    @ViewState private var isAvatarHovered = false
    @ViewState private var isNameHovered = false
    @FocusState private var isNameFocused: Bool
    @ViewState private var activeAvatarSheet: AvatarSheetMode?
    @ViewState private var pendingAvatarAction: PendingAvatarAction?
    @ViewState private var avatarErrorMessage: String?
    @ViewState private var isOpenPanelActive = false
    @ViewState private var activeOpenPanel: NSOpenPanel?
    @ViewState private var isViewVisible = false
    @ViewState private var copiedICode = false
    @ViewState private var copyGeneration = 0

    private enum PendingAvatarAction {
        case adjustExisting(URL)
        case openPicker
    }

    private enum AvatarSheetMode: Identifiable {
        case cropNew(URL)
        case adjustExisting(URL)
        case fullPreview(URL)

        var id: String {
            switch self {
            case .cropNew(let url): return "cropNew-\(url.absoluteString)"
            case .adjustExisting(let url): return "adjustExisting-\(url.absoluteString)"
            case .fullPreview(let url): return "fullPreview-\(url.absoluteString)"
            }
        }
    }

    public init(store: TaskStore, onOpenSettings: @escaping () -> Void = {}) {
        self.store = store
        self.onOpenSettings = onOpenSettings
        _displayNameDraft = State(initialValue: store.settings.userDisplayName)
    }

    private var l10n: TaskatyL10n { TaskatyL10n(language) }
    private var hasAvatar: Bool { store.profileAvatarURL != nil }

    private var physicalLeftPadding: CGFloat {
        store.settings.sidebarPosition == .right ? 84 : 26
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Text(l10n.profile)
                    .font(TaskatyTypography.editorialWindowTitle(serif: store.settings.editorialSerifEnabled))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
            }
            .padding(.leading, language.isRTL ? 26 : physicalLeftPadding)
            .padding(.trailing, language.isRTL ? physicalLeftPadding : 26)
            .frame(height: 60)
            .background(palette.canvas)

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    profileCard
                    iCodeCard
                    settingsLinkRow
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 24)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .onAppear {
            isViewVisible = true
        }
        .onChange(of: store.settings.userDisplayName) { _, newValue in
            if displayNameDraft != newValue {
                displayNameDraft = newValue
            }
        }
        .onDisappear {
            isViewVisible = false
            commitDisplayName()
            pendingAvatarAction = nil
            if let panel = activeOpenPanel {
                activeOpenPanel = nil
                isOpenPanelActive = false
                panel.close()
            } else {
                isOpenPanelActive = false
            }
        }
        .sheet(item: $activeAvatarSheet, onDismiss: {
            guard let nextAction = pendingAvatarAction else { return }
            pendingAvatarAction = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                guard isViewVisible else { return }
                switch nextAction {
                case .adjustExisting:
                    guard let currentURL = store.profileAvatarURL,
                          FileManager.default.isReadableFile(atPath: currentURL.path) else {
                        avatarErrorMessage = l10n.isArabic
                            ? "الصورة المحفوظة لم تعد متاحة."
                            : "The stored photo is no longer available on disk."
                        return
                    }
                    activeAvatarSheet = .adjustExisting(currentURL)
                case .openPicker:
                    openImagePicker()
                }
            }
        }) { mode in
            switch mode {
            case .cropNew(let sourceURL):
                AvatarCropSheetView(
                    imageURL: sourceURL,
                    initialOffsetX: 0.0,
                    initialOffsetY: 0.0,
                    initialScale: 1.0,
                    onCancel: { activeAvatarSheet = nil },
                    onSave: { offsetX, offsetY, scale in
                        saveNewAvatar(from: sourceURL, offsetX: offsetX, offsetY: offsetY, scale: scale)
                        activeAvatarSheet = nil
                    }
                )
                .taskatyPalette(palette)
                .taskatyLanguage(language)

            case .adjustExisting(let storedURL):
                let cfg = store.settings.profileAvatar
                let dims: (width: Int, height: Int)? = {
                    if let w = cfg.pixelWidth, let h = cfg.pixelHeight { return (w, h) }
                    return nil
                }()
                AvatarCropSheetView(
                    imageURL: storedURL,
                    initialOffsetX: cfg.cropOffsetX,
                    initialOffsetY: cfg.cropOffsetY,
                    initialScale: cfg.cropScale,
                    pixelDimensions: dims,
                    onCancel: { activeAvatarSheet = nil },
                    onSave: { offsetX, offsetY, scale in
                        store.updateProfileAvatarCrop(offsetX: offsetX, offsetY: offsetY, scale: scale)
                        if let currentURL = store.profileAvatarURL {
                            _ = store.updateShareableProfileAvatar(from: currentURL, crop: store.settings.profileAvatar)
                            syncAvatarIfCloudflare()
                        }
                        activeAvatarSheet = nil
                    }
                )
                .taskatyPalette(palette)
                .taskatyLanguage(language)

            case .fullPreview(let storedURL):
                let cfg = store.settings.profileAvatar
                AvatarFullPreviewSheet(
                    imageURL: storedURL,
                    pixelWidth: cfg.pixelWidth,
                    pixelHeight: cfg.pixelHeight,
                    fileSizeBytes: cfg.fileSizeBytes,
                    onAdjustFocus: {
                        pendingAvatarAction = .adjustExisting(storedURL)
                        activeAvatarSheet = nil
                    },
                    onChangePhoto: {
                        pendingAvatarAction = .openPicker
                        activeAvatarSheet = nil
                    },
                    onRemove: {
                        store.removeProfileAvatar()
                        store.clearShareableProfileAvatar()
                        deleteAvatarIfCloudflare()
                        avatarErrorMessage = nil
                        activeAvatarSheet = nil
                    },
                    onDone: { activeAvatarSheet = nil }
                )
                .taskatyPalette(palette)
                .taskatyLanguage(language)
            }
        }
    }

    private var profileCard: some View {
        HStack(spacing: 20) {
            Button(action: handleAvatarTap) {
                ZStack {
                    ProfileAvatarView(
                        store: store,
                        size: 72,
                        isActive: true,
                        emitterAlignment: UnitPoint(x: 0.5, y: 0.25),
                        showsFrame: true
                    )

                    if isAvatarHovered {
                        Circle()
                            .fill(Color.black.opacity(0.42))
                            .frame(width: 72, height: 72)
                            .overlay {
                                Image(systemName: hasAvatar ? "arrow.up.left.and.arrow.down.right" : "camera")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Color.white)
                            }
                            .transition(.opacity)
                    }
                }
                .frame(width: 72, height: 72)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) { isAvatarHovered = hovering }
            }
            .help(hasAvatar ? l10n.viewFullPhotoHelp : l10n.uploadPhotoHelp)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    TextField(l10n.yourName, text: $displayNameDraft)
                        .textFieldStyle(.plain)
                        .font(TaskatyTypography.cardTitle)
                        .foregroundStyle(palette.textPrimary)
                        .focused($isNameFocused)
                        .onSubmit { commitDisplayName() }
                        .onChange(of: displayNameDraft) { _, newValue in
                            let cleaned = TaskTextSanitizer.stripControlAndBiDi(
                                newValue,
                                maxLength: AppSettings.maxUserDisplayNameLength
                            )
                            if cleaned != newValue {
                                displayNameDraft = cleaned
                            }
                        }
                        .onChange(of: isNameFocused) { _, focused in
                            if !focused { commitDisplayName() }
                        }

                    Image(systemName: "pencil")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isNameFocused || isNameHovered ? palette.textSecondary : palette.textMuted)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isNameFocused ? palette.interactive : (isNameHovered ? palette.interactive.opacity(0.45) : Color.clear))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isNameFocused ? palette.hairlineStrong : (isNameHovered ? palette.hairline : Color.clear), lineWidth: 0.75)
                }
                .frame(maxWidth: 260, alignment: .leading)
                .onHover { hovering in
                    withAnimation(TaskatyMetrics.easeHover) { isNameHovered = hovering }
                }

                Text(l10n.personalDetailsSubtitle)
                    .font(TaskatyTypography.caption)
                    .foregroundStyle(palette.textTertiary)

                HStack(spacing: 10) {
                    Text(l10n.completedTodaySummary(store.completedTaskCount, store.totalTaskCount))
                        .font(TaskatyTypography.caption)
                        .foregroundStyle(palette.textSecondary)

                    Circle()
                        .fill(palette.textMuted)
                        .frame(width: 3, height: 3)

                    Text(l10n.storedLocally)
                        .font(TaskatyTypography.caption)
                        .foregroundStyle(palette.textTertiary)
                }

                HStack(spacing: 12) {
                    Button(hasAvatar ? l10n.changePhoto : l10n.uploadPhoto) {
                        openImagePicker()
                    }
                    .buttonStyle(.plain)
                    .font(TaskatyTypography.micro.weight(.medium))
                    .foregroundStyle(palette.textSecondary)

                    if store.profileAvatarURL != nil {
                        Button(l10n.adjustFocus) {
                            guard let currentURL = store.profileAvatarURL,
                                  FileManager.default.isReadableFile(atPath: currentURL.path) else {
                                avatarErrorMessage = l10n.isArabic
                                    ? "الصورة المحفوظة لم تعد متاحة."
                                    : "The stored photo is no longer available on disk."
                                return
                            }
                            activeAvatarSheet = .adjustExisting(currentURL)
                        }
                        .buttonStyle(.plain)
                        .font(TaskatyTypography.micro.weight(.medium))
                        .foregroundStyle(palette.textTertiary)

                        Button(l10n.remove) {
                            store.removeProfileAvatar()
                            store.clearShareableProfileAvatar()
                            deleteAvatarIfCloudflare()
                            avatarErrorMessage = nil
                        }
                        .buttonStyle(.plain)
                        .font(TaskatyTypography.micro.weight(.medium))
                        .foregroundStyle(palette.textMuted)
                    }
                }
                .padding(.top, 2)

                if shouldShowD1AvatarStatus {
                    d1AvatarStatusRow
                        .padding(.top, 1)
                }

                if let message = avatarErrorMessage {
                    Text(message)
                        .font(TaskatyTypography.micro)
                        .foregroundStyle(palette.danger)
                }
            }

            Spacer(minLength: 8)
        }
        .padding(20)
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusCard, elevated: true)
    }

    private var iCodeCard: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(l10n.yourUniqueICode)
                    .taskatySectionLabel(palette: palette)

                Text(store.settings.userICode)
                    .font(.system(size: 17, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.textPrimary)
                    .tracking(0.6)
                    .environment(\.layoutDirection, .leftToRight)

                Text(l10n.iCodeNote)
                    .font(TaskatyTypography.caption)
                    .foregroundStyle(palette.textTertiary)
            }

            Spacer()

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(store.settings.userICode, forType: .string)
                copiedICode = true
                copyGeneration &+= 1
                let gen = copyGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if copyGeneration == gen {
                        copiedICode = false
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: copiedICode ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                    Text(copiedICode ? l10n.copied : l10n.copy)
                        .font(TaskatyTypography.caption.weight(.medium))
                }
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                        .fill(palette.interactive)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                        .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusPanel, elevated: false)
    }

    private var settingsLinkRow: some View {
        Button(action: onOpenSettings) {
            HStack(spacing: 12) {
                BacklitIconBadge(
                    systemName: "gearshape",
                    size: 28,
                    isActive: true,
                    emitterAlignment: UnitPoint(x: 0.5, y: 0.28)
                )

                Text(l10n.openAppSettings)
                    .font(TaskatyTypography.sidebarItem)
                    .foregroundStyle(palette.textPrimary)

                Spacer()

                Image(systemName: "chevron.forward")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
            }
            .padding(16)
            .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusPanel, elevated: false)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func commitDisplayName() {
        let sanitized = TaskTextSanitizer.sanitizeTitle(
            displayNameDraft,
            maxLength: AppSettings.maxUserDisplayNameLength
        )
        if sanitized != store.settings.userDisplayName {
            store.updateUserDisplayName(sanitized)
        }
        if displayNameDraft != store.settings.userDisplayName {
            displayNameDraft = store.settings.userDisplayName
        }
    }

    private func handleAvatarTap() {
        avatarErrorMessage = nil
        if let storedURL = store.profileAvatarURL {
            activeAvatarSheet = .fullPreview(storedURL)
        } else {
            openImagePicker()
        }
    }

    private func openImagePicker() {
        guard !isOpenPanelActive else { return }
        isOpenPanelActive = true
        avatarErrorMessage = nil

        let panel = NSOpenPanel()
        panel.title = l10n.uploadPhoto
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.resolvesAliases = true
        activeOpenPanel = panel

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            Task { @MainActor in
                self.isOpenPanelActive = false
                self.activeOpenPanel = nil
                guard self.isViewVisible,
                      response == .OK,
                      let selectedURL = panel.url else { return }
                guard Self.isValidReadableImage(at: selectedURL) else {
                    self.avatarErrorMessage = self.l10n.isArabic
                        ? "الملف المحدد ليس صورة صالحة."
                        : "Selected file is not a valid readable image."
                    return
                }
                self.avatarErrorMessage = nil
                self.activeAvatarSheet = .cropNew(selectedURL)
            }
        }

        if let hostWindow = NSApp.keyWindow, hostWindow.attachedSheet == nil {
            panel.beginSheetModal(for: hostWindow, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    private static func isValidReadableImage(at url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
              !isDir.boolValue,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = attrs[.size] as? NSNumber,
              fileSize.int64Value > 0,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) >= 1 else {
            return false
        }
        return true
    }

    private func saveNewAvatar(from sourceURL: URL, offsetX: Double, offsetY: Double, scale: Double) {
        do {
            try store.setProfileAvatar(
                from: sourceURL,
                cropOffsetX: offsetX,
                cropOffsetY: offsetY,
                cropScale: scale
            )
            if let savedURL = store.profileAvatarURL {
                _ = store.updateShareableProfileAvatar(from: savedURL, crop: store.settings.profileAvatar)
                syncAvatarIfCloudflare()
            }
            avatarErrorMessage = nil
        } catch {
            avatarErrorMessage = "Could not save photo: \(error.localizedDescription)"
        }
    }

    private var shouldShowD1AvatarStatus: Bool {
        store.socialState.connectionMode == .cloudflare
            || store.socialState.shareableProfileAvatarData != nil
    }

    private var hasConfiguredCloudflareHub: Bool {
        guard store.socialState.connectionMode == .cloudflare,
              let host = store.socialState.connectedHubHost,
              !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return true
    }

    private var d1StatusLabel: String {
        switch store.socialState.profileAvatarSyncState {
        case .synced: return l10n.d1AvatarSynced
        case .syncing: return l10n.d1AvatarSyncing
        case .localOnly: return l10n.d1AvatarLocalOnly
        case .failed: return l10n.d1AvatarSyncFailed
        }
    }

    private var d1StatusIcon: String {
        switch store.socialState.profileAvatarSyncState {
        case .synced: return "checkmark.icloud"
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .localOnly: return "icloud"
        case .failed: return "exclamationmark.icloud"
        }
    }

    private var d1StatusColor: Color {
        switch store.socialState.profileAvatarSyncState {
        case .synced: return palette.lightCore
        case .syncing: return palette.textSecondary
        case .localOnly: return palette.textTertiary
        case .failed: return palette.danger.opacity(0.9)
        }
    }

    private var d1AvatarStatusRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: d1StatusIcon)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(d1StatusColor)

                Text(d1StatusLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(d1StatusColor)
            }

            if hasConfiguredCloudflareHub,
               store.socialState.shareableProfileAvatarData != nil,
               (store.socialState.profileAvatarSyncState == .localOnly
                || store.socialState.profileAvatarSyncState == .failed) {
                Button(l10n.syncNowShort) {
                    Task { _ = await store.syncOwnProfileAvatarToD1() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background {
                    Capsule(style: .continuous)
                        .fill(palette.interactive)
                }
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                }
            }
        }
    }

    private func syncAvatarIfCloudflare() {
        guard hasConfiguredCloudflareHub else { return }
        Task { _ = await store.syncOwnProfileAvatarToD1() }
    }

    private func deleteAvatarIfCloudflare() {
        guard hasConfiguredCloudflareHub else { return }
        Task { await store.deleteOwnProfileAvatarFromD1() }
    }
}
