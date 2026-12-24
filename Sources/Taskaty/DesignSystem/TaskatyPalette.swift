import SwiftUI
import TaskatyCore

// MARK: - SwiftUI State Property Wrapper Compatibility

/// Direct alias to `SwiftUI.State<Value>` (the standard SwiftUI property wrapper).
/// On macOS 27.3 Command Line Tools (without Xcode.app), bare `@State` resolves to the
/// new `SwiftUIMacros.StateMacro` plugin which CLT does not bundle; `@ViewState` binds
/// directly to `SwiftUI.State<Value>` with identical runtime storage and `$binding` behavior
/// across macOS 14.0+.
public typealias ViewState<Value> = SwiftUI.State<Value>

// MARK: - Taskaty Palette

/// Resolved visual tokens for Taskaty across Dark (default obsidian) and Light (warm ivory) themes,
/// paired with pure White Light (default) or subtle Ice-Blue Light — strictly zero green light.
public struct TaskatyPalette: Sendable, Equatable {
    public let themeMode: ThemeMode
    public let accentLight: AccentLight

    // MARK: Surfaces
    public let canvas: Color
    public let sidebar: Color
    public let panel: Color
    public let card: Color
    public let cardElevated: Color
    public let interactive: Color
    public let interactiveHover: Color
    public let keycapFill: Color
    public let islandShell: Color
    public let islandCard: Color

    // MARK: Smoked-Glass Gradient Stops
    public let smokedGlassTop: Color
    public let smokedGlassBottom: Color
    public let smokedGlassElevatedTop: Color
    public let smokedGlassElevatedBottom: Color

    // MARK: Borders & Specular Catchlights
    public let hairline: Color
    public let hairlineStrong: Color
    public let specularTop: Color
    public let specularBottom: Color
    public let specularSide: Color
    public let bracketStroke: Color

    // MARK: Ink / Typography
    public let textPrimary: Color
    public let textSecondary: Color
    public let textTertiary: Color
    public let textMuted: Color
    public let textCompleted: Color

    // MARK: Physical Lighting (White Light default, optional Ice Blue — never green)
    public let lightCore: Color
    public let lightEmitter: Color
    public let lightBloom: Color
    public let activeNavTint: Color

    // MARK: Perimeter Progress Ring
    public let ringTrack: Color
    public let ringActive: Color
    public let ringBloom: Color
    public let ringTip: Color

    // MARK: Check Control
    public let checkFillChecked: Color
    public let checkGlyphChecked: Color
    public let checkStrokeUnchecked: Color
    public let checkStrokeHover: Color

    // MARK: Semantic Accents (Restrained, Non-Neon)
    public let warning: Color
    public let danger: Color

    public var isDark: Bool { themeMode == .dark }

    public init(theme: ThemeMode = .dark, accent: AccentLight = .white) {
        self.themeMode = theme
        self.accentLight = accent

        // Emitter physics: always crisp physical white or subtle ice blue (zero green).
        let emitterColor: Color
        let darkBloomColor: Color
        let lightBloomColor: Color
        let darkRingActive: Color
        let lightRingActive: Color
        let darkRingTip: Color
        let lightRingTip: Color

        switch accent {
        case .white:
            emitterColor = Color(hex: 0xFFFFFF)
            darkBloomColor = Color(red: 0.94, green: 0.96, blue: 1.00)
            lightBloomColor = Color(hex: 0x1C1A18)
            darkRingActive = Color(hex: 0xF5F5F7)
            lightRingActive = Color(hex: 0x1C1A18)
            darkRingTip = Color(hex: 0xFFFFFF)
            lightRingTip = Color(hex: 0x1C1A18)
        case .iceBlue:
            emitterColor = Color(hex: 0x86CEFF)
            darkBloomColor = Color(hex: 0x6BBFFF)
            lightBloomColor = Color(hex: 0x2A6DA6)
            darkRingActive = Color(hex: 0x8CD0FF)
            lightRingActive = Color(hex: 0x2B6EA6)
            darkRingTip = Color(hex: 0xE6F5FF)
            lightRingTip = Color(hex: 0x4D9BE0)
        }

        self.lightEmitter = emitterColor

        switch theme {
        case .dark:
            self.canvas = Color(hex: 0x0E0E10)
            self.sidebar = Color(hex: 0x121215)
            self.panel = Color(hex: 0x141417)
            self.card = Color(hex: 0x18181C)
            self.cardElevated = Color(hex: 0x1E1E23)
            self.interactive = Color(hex: 0x202025)
            self.interactiveHover = Color(hex: 0x28282F)
            self.keycapFill = Color(hex: 0x25252B)
            self.islandShell = Color(hex: 0x060608)
            self.islandCard = Color(hex: 0x111114)

            self.smokedGlassTop = Color(hex: 0x0B0B0D)
            self.smokedGlassBottom = Color(hex: 0x141418)
            self.smokedGlassElevatedTop = Color(hex: 0x151519)
            self.smokedGlassElevatedBottom = Color(hex: 0x1B1B20)

            self.hairline = Color.white.opacity(0.07)
            self.hairlineStrong = Color.white.opacity(0.13)
            self.specularTop = Color.white.opacity(0.22)
            self.specularBottom = Color.white.opacity(0.14)
            self.specularSide = Color.white.opacity(0.03)
            self.bracketStroke = Color.white.opacity(0.72)

            self.textPrimary = Color(hex: 0xF5F5F7)
            self.textSecondary = Color(hex: 0x8E8E93)
            self.textTertiary = Color(hex: 0x636366)
            self.textMuted = Color(hex: 0x48484D)
            self.textCompleted = Color(hex: 0x636366)

            self.lightCore = accent == .white ? Color(hex: 0xFFFFFF) : Color(hex: 0xDDF1FF)
            self.lightBloom = darkBloomColor
            self.activeNavTint = accent == .white
                ? Color.white.opacity(0.09)
                : Color(hex: 0x6BBFFF).opacity(0.12)

            self.ringTrack = Color(hex: 0x26262A)
            self.ringActive = darkRingActive
            self.ringBloom = darkBloomColor
            self.ringTip = darkRingTip

            self.checkFillChecked = Color(hex: 0xF5F5F7)
            self.checkGlyphChecked = Color(hex: 0x0E0E10)
            self.checkStrokeUnchecked = Color.white.opacity(0.28)
            self.checkStrokeHover = Color.white.opacity(0.62)

            self.warning = Color(hex: 0xE2AA55)
            self.danger = Color(hex: 0xE5584F)

        case .light:
            self.canvas = Color(hex: 0xF7F5F0)
            self.sidebar = Color(hex: 0xF1EEE8)
            self.panel = Color(hex: 0xF9F7F2)
            self.card = Color(hex: 0xFDFBF7)
            self.cardElevated = Color(hex: 0xFFFFFF)
            self.interactive = Color(hex: 0xEEEAE2)
            self.interactiveHover = Color(hex: 0xE6E1D7)
            self.keycapFill = Color(hex: 0xE9E4DB)
            self.islandShell = Color(hex: 0x08080A) // Seamless with physical MacBook notch hardware
            self.islandCard = Color(hex: 0xFDFBF7)

            self.smokedGlassTop = Color(hex: 0xFDFBF7)
            self.smokedGlassBottom = Color(hex: 0xF5F1E9)
            self.smokedGlassElevatedTop = Color(hex: 0xFFFFFF)
            self.smokedGlassElevatedBottom = Color(hex: 0xF8F5EE)

            self.hairline = Color.black.opacity(0.07)
            self.hairlineStrong = Color.black.opacity(0.13)
            self.specularTop = Color.white.opacity(0.88)
            self.specularBottom = Color.black.opacity(0.08)
            self.specularSide = Color.black.opacity(0.03)
            self.bracketStroke = Color(hex: 0x1C1A18).opacity(0.58)

            self.textPrimary = Color(hex: 0x1C1A18)
            self.textSecondary = Color(hex: 0x6F6961)
            self.textTertiary = Color(hex: 0x8C857D)
            self.textMuted = Color(hex: 0xB5AEA5)
            self.textCompleted = Color(hex: 0x9C958C)

            self.lightCore = accent == .white ? Color(hex: 0x1C1A18) : Color(hex: 0x2B6EA6)
            self.lightBloom = lightBloomColor
            self.activeNavTint = accent == .white
                ? Color(hex: 0x1C1A18).opacity(0.06)
                : Color(hex: 0x2B6EA6).opacity(0.10)

            self.ringTrack = Color(hex: 0xE5E0D8)
            self.ringActive = lightRingActive
            self.ringBloom = lightBloomColor
            self.ringTip = lightRingTip

            self.checkFillChecked = Color(hex: 0x1C1A18)
            self.checkGlyphChecked = Color(hex: 0xFDFBF7)
            self.checkStrokeUnchecked = Color(hex: 0xC4BDB3)
            self.checkStrokeHover = Color(hex: 0x6F6961)

            self.warning = Color(hex: 0xB8791E)
            self.danger = Color(hex: 0xC63B32)
        }
    }

    public static func resolve(from settings: AppSettings) -> TaskatyPalette {
        TaskatyPalette(theme: settings.themeMode, accent: settings.accentLight)
    }

    public static let defaultDark = TaskatyPalette(theme: .dark, accent: .white)
    public static let defaultLight = TaskatyPalette(theme: .light, accent: .white)

    public var colorScheme: ColorScheme {
        isDark ? .dark : .light
    }
}

// MARK: - Typography Scale

public enum TaskatyTypography {
    public static let windowTitle = Font.system(size: 20, weight: .semibold, design: .default)
    public static let cardTitle = Font.system(size: 16, weight: .semibold, design: .default)
    public static let sectionHeader = Font.system(size: 10.5, weight: .semibold, design: .default)
    public static let sidebarBrand = Font.system(size: 14.5, weight: .semibold, design: .default)
    public static let sidebarItem = Font.system(size: 13, weight: .medium, design: .default)
    public static let taskTitle = Font.system(size: 13.5, weight: .regular, design: .default)
    public static let taskTitleMedium = Font.system(size: 13.5, weight: .medium, design: .default)
    public static let stepTitle = Font.system(size: 12.5, weight: .regular, design: .default)
    public static let caption = Font.system(size: 11.5, weight: .regular, design: .default)
    public static let micro = Font.system(size: 10.5, weight: .medium, design: .default)
    public static let keycap = Font.system(size: 10.5, weight: .medium, design: .rounded)
    public static let numeric = Font.system(size: 12, weight: .medium, design: .default).monospacedDigit()
    public static let numericSmall = Font.system(size: 11, weight: .medium, design: .default).monospacedDigit()

    public static let sectionTracking: CGFloat = 0.9
}

// MARK: - Metrics, Corner Radii & Motion

public enum TaskatyMetrics {
    // Continuous Apple squircle radii
    public static let radiusWindow: CGFloat = 18
    public static let radiusCard: CGFloat = 16
    public static let radiusPanel: CGFloat = 14
    public static let radiusRow: CGFloat = 10
    public static let radiusBadge: CGFloat = 8
    public static let radiusPill: CGFloat = 7
    public static let radiusKeycap: CGFloat = 5
    public static let radiusIsland: CGFloat = 22

    // Touch + trackpad ergonomics (MacBook Pro M5 Pro)
    public static let minHitTarget: CGFloat = 34
    public static let comfortableHitTarget: CGFloat = 40
    public static let rowMinHeight: CGFloat = 40

    // Tactile motion curves
    public static let springTactile = Animation.spring(response: 0.30, dampingFraction: 0.74)
    public static let springSnappy = Animation.spring(response: 0.22, dampingFraction: 0.80)
    public static let easeHover = Animation.easeOut(duration: 0.14)
}

// MARK: - Environment Injection

private struct TaskatyPaletteKey: EnvironmentKey {
    static let defaultValue: TaskatyPalette = .defaultDark
}

public extension EnvironmentValues {
    var taskatyPalette: TaskatyPalette {
        get { self[TaskatyPaletteKey.self] }
        set { self[TaskatyPaletteKey.self] = newValue }
    }
}

public extension View {
    func taskatyPalette(_ palette: TaskatyPalette) -> some View {
        environment(\.taskatyPalette, palette)
    }

    /// Tracked micro-caps header matching SmartShort's `MAIN MENU` / `PROJECTS` labels.
    func taskatySectionLabel(palette: TaskatyPalette) -> some View {
        self
            .font(TaskatyTypography.sectionHeader)
            .tracking(TaskatyTypography.sectionTracking)
            .textCase(.uppercase)
            .foregroundStyle(palette.textTertiary)
    }
}

// MARK: - Hex Color Initializer

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
