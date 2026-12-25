import AppKit
import SwiftUI
import TaskatyCore

// MARK: - Collapsible App Icon Picker & Visual Dock Showcase

/// Starts **closed by default** inside Profile & Settings → Appearance & Layout.
/// When expanded, reveals:
/// 1. A refined miniature macOS desktop + frosted bottom Dock stage (NO "Preview" wording!)
/// 2. All 5 icon concepts rendered in the active theme
/// 3. All 6 themes rendered for the currently selected icon concept
/// Selecting any concept or theme persists via `TaskStore` and immediately updates the live
/// Dock bar and `/Applications/Taskaty.app` via `AppIconManager`.
public struct AppIconPickerSection: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let store: TaskStore

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    @ViewState private var isExpanded: Bool
    @ViewState private var isHeaderHovered = false
    @ViewState private var statusNote: String?

    public init(store: TaskStore, initiallyExpanded: Bool = false) {
        self.store = store
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    private var currentConfig: AppIconConfig {
        store.settings.appIcon
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Closed / Trigger Row
            Button {
                withAnimation(TaskatyMetrics.springSnappy) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    Image(nsImage: AppIconRenderer.previewNSImage(
                        concept: currentConfig.concept,
                        theme: currentConfig.theme,
                        pointSize: 30
                    ))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.appIconTitle)
                            .font(TaskatyTypography.taskTitleMedium)
                            .foregroundStyle(palette.textPrimary)

                        Text("\(currentConfig.concept.displayName) · \(currentConfig.theme.displayName)")
                            .font(TaskatyTypography.caption)
                            .foregroundStyle(palette.textTertiary)
                    }

                    Spacer(minLength: 12)

                    Image(systemName: isExpanded ? "chevron.down" : "chevron.forward")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isHeaderHovered ? palette.textPrimary : palette.textTertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(isHeaderHovered ? palette.interactive.opacity(0.32) : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(TaskatyMetrics.easeHover) {
                    isHeaderHovered = hovering
                }
            }
            .accessibilityLabel("App Icon, \(currentConfig.concept.displayName), \(currentConfig.theme.displayName)")

            if isExpanded {
                VStack(alignment: .leading, spacing: 16) {
                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 1)

                    // 1. Visual macOS Desktop + Frosted Dock Stage (ZERO "Preview" label text!)
                    visualDockStage

                    // 2. 5 Icon Concepts Row
                    VStack(alignment: .leading, spacing: 8) {
                        Text(l10n.isArabic ? "النمط" : "Style")
                            .taskatySectionLabel(palette: palette)
                            .padding(.horizontal, 2)

                        HStack(spacing: 8) {
                            ForEach(AppIconConcept.allCases) { concept in
                                conceptTile(concept)
                            }
                        }
                    }

                    // 3. Selected Icon's 6 Themes Strip
                    VStack(alignment: .leading, spacing: 8) {
                        Text(l10n.isArabic ? "المظهر" : "Theme")
                            .taskatySectionLabel(palette: palette)
                            .padding(.horizontal, 2)

                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(minimum: 56), spacing: 6), count: 6),
                            spacing: 6
                        ) {
                            ForEach(AppIconTheme.allCases) { theme in
                                themeTile(theme)
                            }
                        }
                    }

                    if let note = statusNote {
                        Text(note)
                            .font(TaskatyTypography.micro)
                            .foregroundStyle(palette.textTertiary)
                            .padding(.horizontal, 2)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - Miniature macOS Desktop + Frosted Dock Stage

    private var visualDockStage: some View {
        let heroImage = AppIconRenderer.previewNSImage(
            concept: currentConfig.concept,
            theme: currentConfig.theme,
            pointSize: 72
        )
        let dockImage = AppIconRenderer.previewNSImage(
            concept: currentConfig.concept,
            theme: currentConfig.theme,
            pointSize: 32
        )
        let swatch = AppIconRenderer.themeSwatchColor(for: currentConfig.theme)
        let isLightIcon = currentConfig.theme == .warmIvory

        return ZStack {
            // Subtle architectural backdrop tailored to active icon lighting
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: isLightIcon
                            ? [Color(hex: 0x202228), Color(hex: 0x15161B)]
                            : [Color(hex: 0x0B0C10), Color(hex: 0x14151B)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            // Soft directional backlight halo behind the hero icon
            RadialGradient(
                stops: [
                    .init(color: swatch.light.opacity(isLightIcon ? 0.14 : 0.18), location: 0.0),
                    .init(color: .clear, location: 0.72)
                ],
                center: UnitPoint(x: 0.5, y: 0.36),
                startRadius: 8,
                endRadius: 118
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(spacing: 14) {
                // Hero Icon + subtle inverted floor reflection
                VStack(spacing: 0) {
                    Image(nsImage: heroImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 72, height: 72)
                        .shadow(color: Color.black.opacity(0.45), radius: 12, x: 0, y: 6)

                    Image(nsImage: heroImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 72, height: 18)
                        .scaleEffect(x: 1, y: -1)
                        .opacity(0.14)
                        .mask(
                            LinearGradient(
                                colors: [Color.white, Color.clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .offset(y: -4)
                }
                .padding(.top, 14)

                // Frosted miniature macOS bottom Dock strip
                HStack(spacing: 10) {
                    ghostDockIcon(opacity: 0.14)
                    ghostDockIcon(opacity: 0.11)

                    // Active Taskaty icon seated in the Dock with running indicator dot
                    VStack(spacing: 3) {
                        Image(nsImage: dockImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 30, height: 30)
                            .shadow(color: Color.black.opacity(0.42), radius: 4, x: 0, y: 2)

                        Circle()
                            .fill(Color.white.opacity(0.85))
                            .frame(width: 3, height: 3)
                    }
                    .offset(y: -1)

                    ghostDockIcon(opacity: 0.11)
                    ghostDockIcon(opacity: 0.14)
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 4)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.15), lineWidth: 0.75)
                        }
                }
                .padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 172)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .animation(TaskatyMetrics.springSnappy, value: currentConfig)
    }

    private func ghostDockIcon(opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
            .fill(Color.white.opacity(opacity))
            .frame(width: 24, height: 24)
            .overlay {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
            }
            .padding(.bottom, 6)
    }

    // MARK: - 5 Icon Concept Tiles

    private func conceptTile(_ concept: AppIconConcept) -> some View {
        let isSelected = currentConfig.concept == concept

        return Button {
            selectConfig(AppIconConfig(concept: concept, theme: currentConfig.theme))
        } label: {
            VStack(spacing: 6) {
                Image(nsImage: AppIconRenderer.previewNSImage(
                    concept: concept,
                    theme: currentConfig.theme,
                    pointSize: 44
                ))
                .resizable()
                .interpolation(.high)
                .frame(width: 44, height: 44)
                .scaleEffect(isSelected ? 1.04 : 0.96)

                Text(concept.displayName)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? palette.activeNavTint : palette.panel.opacity(0.55))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? (palette.isDark ? palette.lightCore.opacity(0.55) : palette.textPrimary.opacity(0.45))
                            : palette.hairline,
                        lineWidth: isSelected ? 1.1 : 0.75
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(concept.subtitle)
        .accessibilityLabel("\(concept.displayName) icon style")
    }

    // MARK: - 6 Theme Variant Tiles (Rendered for Selected Concept)

    private func themeTile(_ theme: AppIconTheme) -> some View {
        let isSelected = currentConfig.theme == theme

        return Button {
            selectConfig(AppIconConfig(concept: currentConfig.concept, theme: theme))
        } label: {
            VStack(spacing: 5) {
                Image(nsImage: AppIconRenderer.previewNSImage(
                    concept: currentConfig.concept,
                    theme: theme,
                    pointSize: 38
                ))
                .resizable()
                .interpolation(.high)
                .frame(width: 38, height: 38)

                Text(shortThemeLabel(theme))
                    .font(.system(size: 9.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? palette.activeNavTint : Color.clear)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? (palette.isDark ? palette.lightCore.opacity(0.55) : palette.textPrimary.opacity(0.45))
                            : palette.hairline.opacity(0.65),
                        lineWidth: isSelected ? 1.1 : 0.75
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(theme.displayName) theme")
    }

    private func shortThemeLabel(_ theme: AppIconTheme) -> String {
        switch theme {
        case .obsidianWhite: return "Obsidian"
        case .midnightIce: return "Ice"
        case .warmIvory: return "Ivory"
        case .brushedTitanium: return "Titanium"
        case .nocturneChampagne: return "Champagne"
        case .stealthMatte: return "Stealth"
        }
    }

    // MARK: - Selection Handler

    private func selectConfig(_ newConfig: AppIconConfig) {
        withAnimation(TaskatyMetrics.springSnappy) {
            store.updateAppIcon(newConfig)
        }
        let result = AppIconManager.shared.apply(config: newConfig, persistToBundle: true)
        statusNote = result.readOnlyFallbackNote
    }
}
