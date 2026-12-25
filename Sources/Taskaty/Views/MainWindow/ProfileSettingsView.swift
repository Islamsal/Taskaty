import SwiftUI
import TaskatyCore

// MARK: - App Settings View

/// Smoked-glass Settings groups controlling language, appearance, editorial serif typography,
/// white/ice-blue/antho lighting, sidebar side, App Icon picker, Dynamic Island behavior,
/// pre-midnight alert, and Launch at Login.
/// Personal profile details (photo, display name, iCode) live in `ProfileDetailsView`.
public struct ProfileSettingsView: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let store: TaskStore
    public let onPreviewDynamicIsland: (() -> Void)?

    @ViewState private var isPreviewHovered = false

    public init(store: TaskStore, onPreviewDynamicIsland: (() -> Void)? = nil) {
        self.store = store
        self.onPreviewDynamicIsland = onPreviewDynamicIsland
    }

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    private var physicalLeftHeaderPadding: CGFloat {
        store.settings.sidebarPosition == .right ? 84 : 26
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
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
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
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(TaskatyTypography.taskTitleMedium)
                    .foregroundStyle(palette.textPrimary)

                Text(subtitle)
                    .font(TaskatyTypography.caption)
                    .foregroundStyle(palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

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
                        .lineLimit(1)
                        .padding(.horizontal, 9)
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
}
