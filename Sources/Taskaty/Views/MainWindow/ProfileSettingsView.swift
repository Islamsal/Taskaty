import AppKit
import ImageIO
import SwiftUI
import TaskatyCore
import UniformTypeIdentifiers

// MARK: - Profile & Settings View

/// Clean Profile header (with lossless avatar upload, circular focus picker, and Settings-only
/// full-resolution preview lightbox) and smoked-glass Settings groups controlling appearance,
/// white/ice-blue lighting, sidebar side, Dynamic Island behavior, pre-midnight alert,
/// and Launch at Login.
public struct ProfileSettingsView: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let store: TaskStore
    public let onPreviewDynamicIsland: (() -> Void)?

    @ViewState private var displayNameDraft: String
    @ViewState private var isPreviewHovered = false
    @ViewState private var isAvatarHovered = false
    @ViewState private var isNameHovered = false
    @FocusState private var isNameFocused: Bool
    @ViewState private var activeAvatarSheet: AvatarSheetMode?
    @ViewState private var pendingAvatarAction: PendingAvatarAction?
    @ViewState private var avatarErrorMessage: String?
    @ViewState private var isOpenPanelActive = false
    @ViewState private var activeOpenPanel: NSOpenPanel?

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

    public init(store: TaskStore, onPreviewDynamicIsland: (() -> Void)? = nil) {
        self.store = store
        self.onPreviewDynamicIsland = onPreviewDynamicIsland
        _displayNameDraft = State(initialValue: store.settings.userDisplayName)
    }

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    private var physicalLeftHeaderPadding: CGFloat {
        store.settings.sidebarPosition == .right ? 84 : 26
    }

    private var hasAvatar: Bool {
        store.profileAvatarURL != nil
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Text(l10n.settings)
                    .font(TaskatyTypography.editorialWindowTitle(serif: store.settings.editorialSerifEnabled))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
            }
            .padding(.leading, language.isRTL ? 26 : physicalLeftHeaderPadding)
            .padding(.trailing, language.isRTL ? physicalLeftHeaderPadding : 26)
            .frame(height: 60)
            .background(palette.canvas)

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    appearanceGroup
                    dynamicIslandGroup
                    workflowGroup
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 22)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .onChange(of: store.settings.userDisplayName) { _, newValue in
            if displayNameDraft != newValue {
                displayNameDraft = newValue
            }
        }
        .onDisappear {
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
            // Defer briefly so AppKit completes sheet window teardown before presenting the next panel/sheet
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                switch nextAction {
                case .adjustExisting(let url):
                    guard FileManager.default.isReadableFile(atPath: url.path) else {
                        avatarErrorMessage = "The stored photo is no longer available on disk."
                        return
                    }
                    activeAvatarSheet = .adjustExisting(url)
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
                    onCancel: {
                        activeAvatarSheet = nil
                    },
                    onSave: { offsetX, offsetY, scale in
                        saveNewAvatar(from: sourceURL, offsetX: offsetX, offsetY: offsetY, scale: scale)
                        activeAvatarSheet = nil
                    }
                )
                .taskatyPalette(palette)

            case .adjustExisting(let storedURL):
                let cfg = store.settings.profileAvatar
                let dims: (width: Int, height: Int)? = {
                    if let w = cfg.pixelWidth, let h = cfg.pixelHeight {
                        return (w, h)
                    }
                    return nil
                }()
                AvatarCropSheetView(
                    imageURL: storedURL,
                    initialOffsetX: cfg.cropOffsetX,
                    initialOffsetY: cfg.cropOffsetY,
                    initialScale: cfg.cropScale,
                    pixelDimensions: dims,
                    onCancel: {
                        activeAvatarSheet = nil
                    },
                    onSave: { offsetX, offsetY, scale in
                        store.updateProfileAvatarCrop(offsetX: offsetX, offsetY: offsetY, scale: scale)
                        activeAvatarSheet = nil
                    }
                )
                .taskatyPalette(palette)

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
                        avatarErrorMessage = nil
                        activeAvatarSheet = nil
                    },
                    onDone: {
                        activeAvatarSheet = nil
                    }
                )
                .taskatyPalette(palette)
            }
        }
    }

    // MARK: - Profile Header Card

    private var profileHeaderCard: some View {
        HStack(spacing: 18) {
            // Clickable 64pt circular avatar (upload if empty, full uncropped preview if set)
            Button {
                handleAvatarTap()
            } label: {
                ZStack {
                    ProfileAvatarView(
                        store: store,
                        size: 64,
                        isActive: true,
                        emitterAlignment: UnitPoint(x: 0.5, y: 0.25)
                    )

                    if isAvatarHovered {
                        Group {
                            if hasAvatar {
                                Circle()
                                    .fill(Color.black.opacity(0.38))
                                    .frame(width: 64, height: 64)
                                    .overlay {
                                        Circle()
                                            .strokeBorder(Color.white.opacity(0.65), lineWidth: 1.5)
                                    }
                                    .overlay {
                                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(Color.white)
                                    }
                            } else {
                                Circle()
                                    .fill(Color.black.opacity(0.45))
                                    .frame(width: 64, height: 64)
                                    .overlay {
                                        Image(systemName: "camera")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(Color.white)
                                    }
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .frame(width: 64, height: 64)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    isAvatarHovered = hovering
                }
            }
            .help(hasAvatar ? "Click to view full original photo" : "Click to upload a profile photo")
            .accessibilityLabel(hasAvatar ? "View full original profile photo" : "Upload profile photo")

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    TextField("Your name", text: $displayNameDraft)
                        .textFieldStyle(.plain)
                        .font(TaskatyTypography.cardTitle)
                        .foregroundStyle(palette.textPrimary)
                        .focused($isNameFocused)
                        .onSubmit { commitDisplayName() }
                        .onChange(of: displayNameDraft) { _, newValue in
                            if newValue.count > AppSettings.maxUserDisplayNameLength {
                                displayNameDraft = String(newValue.prefix(AppSettings.maxUserDisplayNameLength))
                            }
                            store.updateUserDisplayName(displayNameDraft)
                        }
                        .onChange(of: isNameFocused) { _, focused in
                            if !focused {
                                commitDisplayName()
                            }
                        }

                    Image(systemName: "pencil")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isNameFocused || isNameHovered ? palette.textSecondary : palette.textMuted)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            isNameFocused
                                ? palette.interactive
                                : (isNameHovered ? palette.interactive.opacity(0.45) : Color.clear)
                        )
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            isNameFocused
                                ? palette.hairlineStrong
                                : (isNameHovered ? palette.hairline : Color.clear),
                            lineWidth: 0.75
                        )
                }
                .frame(maxWidth: 260, alignment: .leading)
                .offset(x: -8)
                .onHover { hovering in
                    withAnimation(TaskatyMetrics.easeHover) {
                        isNameHovered = hovering
                    }
                }

                HStack(spacing: 10) {
                    Text("\(store.completedTaskCount) of \(store.totalTaskCount) completed today")
                        .font(TaskatyTypography.caption)
                        .foregroundStyle(palette.textSecondary)

                    Circle()
                        .fill(palette.textMuted)
                        .frame(width: 3, height: 3)

                    Text("Stored locally on this Mac")
                        .font(TaskatyTypography.caption)
                        .foregroundStyle(palette.textTertiary)
                }

                // Subtle discoverability controls for avatar management
                HStack(spacing: 12) {
                    Button(hasAvatar ? "Change Photo" : "Upload Photo") {
                        openImagePicker()
                    }
                    .buttonStyle(.plain)
                    .font(TaskatyTypography.micro.weight(.medium))
                    .foregroundStyle(palette.textSecondary)

                    if let storedURL = store.profileAvatarURL {
                        Button("Adjust Focus") {
                            activeAvatarSheet = .adjustExisting(storedURL)
                        }
                        .buttonStyle(.plain)
                        .font(TaskatyTypography.micro.weight(.medium))
                        .foregroundStyle(palette.textTertiary)

                        Button("Remove") {
                            store.removeProfileAvatar()
                            avatarErrorMessage = nil
                        }
                        .buttonStyle(.plain)
                        .font(TaskatyTypography.micro.weight(.medium))
                        .foregroundStyle(palette.textMuted)
                    }
                }
                .padding(.top, 2)

                if let message = avatarErrorMessage {
                    Text(message)
                        .font(TaskatyTypography.micro)
                        .foregroundStyle(palette.danger)
                }
            }

            Spacer(minLength: 8)
        }
        .padding(18)
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusCard, elevated: true)
    }

    // MARK: - Dynamic Island Group

    private var dynamicIslandGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n.dynamicIslandSection)
                .taskatySectionLabel(palette: palette)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                settingsRow(
                    title: l10n.autoPopupInterval,
                    subtitle: l10n.autoPopupSubtitle
                ) {
                    HStack(spacing: 8) {
                        Picker("", selection: Binding(
                            get: { store.settings.islandPopupIntervalHours },
                            set: { value in
                                store.updateSettings { $0.islandPopupIntervalHours = value }
                            }
                        )) {
                            ForEach(AppSettings.presetPopupIntervals, id: \.self) { hours in
                                Text(AppSettings.label(forPopupIntervalHours: hours, language: language))
                                    .tag(hours)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 140)

                        if let onPreviewDynamicIsland {
                            Button(action: onPreviewDynamicIsland) {
                                Text(l10n.previewNow)
                                    .font(TaskatyTypography.caption.weight(.medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .background {
                                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                                            .fill(isPreviewHovered ? palette.interactiveHover : palette.interactive)
                                    }
                                    .overlay {
                                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                                            .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                withAnimation(TaskatyMetrics.easeHover) {
                                    isPreviewHovered = hovering
                                }
                            }
                        }
                    }
                }

                rowDivider

                settingsRow(
                    title: l10n.hoverIslandTitle,
                    subtitle: l10n.hoverIslandSubtitle
                ) {
                    Toggle("", isOn: Binding(
                        get: { store.settings.islandHoverEnabled },
                        set: { value in
                            store.updateSettings { $0.islandHoverEnabled = value }
                        }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
            }
            .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusPanel, elevated: false)
        }
    }

    // MARK: - Appearance & Layout Group

    private var appearanceGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n.appearanceLayoutSection)
                .taskatySectionLabel(palette: palette)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                settingsRow(
                    title: l10n.languageTitle,
                    subtitle: l10n.languageSubtitle
                ) {
                    segmentedPicker(
                        options: AppLanguage.allCases,
                        selected: store.settings.language,
                        label: \.nativeDisplayName
                    ) { lang in
                        store.updateSettings { $0.language = lang }
                    }
                }

                rowDivider

                settingsRow(
                    title: l10n.themeTitle,
                    subtitle: l10n.themeSubtitle
                ) {
                    segmentedPicker(
                        options: ThemeMode.allCases,
                        selected: store.settings.themeMode,
                        label: { l10n.themeName($0) }
                    ) { mode in
                        store.updateSettings { $0.themeMode = mode }
                    }
                }

                rowDivider

                settingsRow(
                    title: l10n.accentLightTitle,
                    subtitle: l10n.accentLightSubtitle
                ) {
                    segmentedPicker(
                        options: AccentLight.allCases,
                        selected: store.settings.accentLight,
                        label: { accent in
                            accent.displayName(for: store.settings.themeMode, language: language)
                        }
                    ) { accent in
                        store.updateSettings { $0.accentLight = accent }
                    }
                }

                rowDivider

                settingsRow(
                    title: l10n.editorialSerifTitle,
                    subtitle: l10n.editorialSerifSubtitle
                ) {
                    Toggle("", isOn: Binding(
                        get: { store.settings.editorialSerifEnabled },
                        set: { value in
                            store.updateSettings { $0.editorialSerifEnabled = value }
                        }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                }

                rowDivider

                settingsRow(
                    title: l10n.navSideTitle,
                    subtitle: l10n.navSideSubtitle
                ) {
                    segmentedPicker(
                        options: SidebarPosition.allCases,
                        selected: store.settings.sidebarPosition,
                        label: { l10n.sideName($0) }
                    ) { side in
                        store.updateSettings { $0.sidebarPosition = side }
                    }
                }
                rowDivider

                AppIconPickerSection(store: store)
            }
            .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusPanel, elevated: false)
        }
    }

    // MARK: - Schedule & System Group

    private var workflowGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n.scheduleSystemSection)
                .taskatySectionLabel(palette: palette)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                settingsRow(
                    title: l10n.preMidnightAlertTitle,
                    subtitle: l10n.preMidnightAlertSubtitle
                ) {
                    Toggle("", isOn: Binding(
                        get: { store.settings.preMidnightAlertEnabled },
                        set: { value in
                            store.updateSettings { $0.preMidnightAlertEnabled = value }
                        }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                }

                rowDivider

                settingsRow(
                    title: l10n.launchAtLoginTitle,
                    subtitle: LaunchAtLoginManager.isBundledApp
                        ? l10n.launchAtLoginBundled
                        : l10n.launchAtLoginUnbundled
                ) {
                    Toggle("", isOn: Binding(
                        get: { store.settings.launchAtLogin },
                        set: { value in
                            store.updateSettings { $0.launchAtLogin = value }
                        }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!LaunchAtLoginManager.isBundledApp)
                    .opacity(LaunchAtLoginManager.isBundledApp ? 1.0 : 0.55)
                }
            }
            .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusPanel, elevated: false)
        }
    }

    // MARK: - Avatar Actions

    private func handleAvatarTap() {
        avatarErrorMessage = nil
        if let storedURL = store.profileAvatarURL {
            activeAvatarSheet = .fullPreview(storedURL)
        } else {
            openImagePicker()
        }
    }

    private func openImagePicker() {
        // Re-entrancy guard: never allow two overlapping file panels
        guard !isOpenPanelActive else { return }
        isOpenPanelActive = true
        avatarErrorMessage = nil

        let panel = NSOpenPanel()
        panel.title = "Choose Profile Photo"
        panel.message = "Taskaty preserves your image in its exact original quality."
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.resolvesAliases = true
        activeOpenPanel = panel

        // Asynchronous non-blocking presentation — NEVER use synchronous panel.runModal()!
        panel.begin { response in
            Task { @MainActor in
                self.isOpenPanelActive = false
                self.activeOpenPanel = nil

                guard response == .OK, let selectedURL = panel.url else {
                    return
                }

                guard Self.isValidReadableImage(at: selectedURL) else {
                    self.avatarErrorMessage = "Selected file is not a valid readable image."
                    return
                }

                self.avatarErrorMessage = nil
                self.activeAvatarSheet = .cropNew(selectedURL)
            }
        }
    }

    private static func isValidReadableImage(at url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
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
            avatarErrorMessage = nil
        } catch {
            avatarErrorMessage = "Could not save photo: \(error.localizedDescription)"
        }
    }

    // MARK: - Shared Row Helpers

    private var rowDivider: some View {
        Rectangle()
            .fill(palette.hairline)
            .frame(height: 1)
            .padding(.horizontal, 16)
    }

    private func settingsRow<Control: View>(
        title: String,
        subtitle: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(TaskatyTypography.taskTitleMedium)
                    .foregroundStyle(palette.textPrimary)

                Text(subtitle)
                    .font(TaskatyTypography.caption)
                    .foregroundStyle(palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private func segmentedPicker<Option: Hashable>(
        options: [Option],
        selected: Option,
        label: @escaping (Option) -> String,
        onSelect: @escaping (Option) -> Void
    ) -> some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selected
                Button {
                    withAnimation(TaskatyMetrics.springSnappy) {
                        onSelect(option)
                    }
                } label: {
                    Text(label(option))
                        .font(TaskatyTypography.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .fixedSize(horizontal: true, vertical: false)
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
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                .fill(palette.panel)
        }
        .overlay {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 0.75)
        }
    }

    private func commitDisplayName() {
        store.updateUserDisplayName(displayNameDraft)
        displayNameDraft = store.settings.userDisplayName
    }
}
