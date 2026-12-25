import Foundation

/// Supported UI languages for Taskaty (English default, Arabic with RTL support).
public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case english = "en"
    case arabic = "ar"

    public var id: String { rawValue }

    public var nativeDisplayName: String {
        switch self {
        case .english: return "English"
        case .arabic: return "العربية"
        }
    }

    public var isRTL: Bool {
        self == .arabic
    }
}

/// Visual appearance theme for Taskaty.
public enum ThemeMode: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case dark
    case light

    public var displayName: String {
        switch self {
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

/// Accent illumination tone (monochrome white/dark, subtle ice blue, or warm Antho terracotta — never green).
public enum AccentLight: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case white
    case iceBlue
    case antho

    public var displayName: String {
        displayName(for: .dark, language: .english)
    }

    /// Theme- and language-aware label. In Light Mode, the monochrome option is labeled
    /// "Dark Light" (label only — underlying Light Mode colors remain identical).
    public func displayName(for themeMode: ThemeMode, language: AppLanguage = .english) -> String {
        switch (self, themeMode, language) {
        case (.white, .dark, .english): return "White Light"
        case (.white, .light, .english): return "Dark Light"
        case (.white, .dark, .arabic): return "إضاءة بيضاء"
        case (.white, .light, .arabic): return "إضاءة داكنة"
        case (.iceBlue, _, .english): return "Ice Blue"
        case (.iceBlue, _, .arabic): return "أزرق جليدي"
        case (.antho, _, .english): return "Antho"
        case (.antho, _, .arabic): return "أنثو"
        }
    }
}

/// Docked side for the collapsible utility sidebar in the main window (Left by default).
public enum SidebarPosition: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case left
    case right

    public var displayName: String {
        switch self {
        case .left: return "Left"
        case .right: return "Right"
        }
    }
}

/// Lossless profile avatar configuration storing only the original filename and non-destructive crop framing.
/// The underlying image file is persisted verbatim (byte-for-byte) with zero re-encoding or compression.
public struct ProfileAvatarConfig: Codable, Equatable, Hashable, Sendable {
    public static let validOffsetRange: ClosedRange<Double> = -1.0...1.0
    public static let validScaleRange: ClosedRange<Double> = 1.0...6.0

    public var filename: String?
    public var cropOffsetX: Double
    public var cropOffsetY: Double
    public var cropScale: Double
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var fileSizeBytes: Int?

    public var hasImage: Bool {
        guard let filename else { return false }
        return !filename.isEmpty
    }

    public init(
        filename: String? = nil,
        cropOffsetX: Double = 0.0,
        cropOffsetY: Double = 0.0,
        cropScale: Double = 1.0,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        fileSizeBytes: Int? = nil
    ) {
        self.filename = filename
        self.cropOffsetX = Self.clampOffset(cropOffsetX)
        self.cropOffsetY = Self.clampOffset(cropOffsetY)
        self.cropScale = Self.clampScale(cropScale)
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileSizeBytes = fileSizeBytes
    }

    public static func clampOffset(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        return min(max(value, validOffsetRange.lowerBound), validOffsetRange.upperBound)
    }

    public static func clampScale(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, validScaleRange.lowerBound), validScaleRange.upperBound)
    }

    private enum CodingKeys: String, CodingKey {
        case filename
        case cropOffsetX
        case cropOffsetY
        case cropScale
        case pixelWidth
        case pixelHeight
        case fileSizeBytes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.filename = try container.decodeIfPresent(String.self, forKey: .filename)
        let rawX = try container.decodeIfPresent(Double.self, forKey: .cropOffsetX) ?? 0.0
        let rawY = try container.decodeIfPresent(Double.self, forKey: .cropOffsetY) ?? 0.0
        let rawScale = try container.decodeIfPresent(Double.self, forKey: .cropScale) ?? 1.0
        self.cropOffsetX = Self.clampOffset(rawX)
        self.cropOffsetY = Self.clampOffset(rawY)
        self.cropScale = Self.clampScale(rawScale)
        self.pixelWidth = try container.decodeIfPresent(Int.self, forKey: .pixelWidth)
        self.pixelHeight = try container.decodeIfPresent(Int.self, forKey: .pixelHeight)
        self.fileSizeBytes = try container.decodeIfPresent(Int.self, forKey: .fileSizeBytes)
    }
}

/// Available Taskaty macOS app icon geometries (matching `icon-studio.html`).
public enum AppIconConcept: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case perimeterHalo
    case eclipseDisc
    case progressionMonolith
    case horizonIsland
    case horologyAperture

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .perimeterHalo: return "Perimeter Halo"
        case .eclipseDisc: return "Eclipse Disc"
        case .progressionMonolith: return "Progression Monolith"
        case .horizonIsland: return "Horizon Island"
        case .horologyAperture: return "Horology Aperture"
        }
    }

    public var subtitle: String {
        switch self {
        case .perimeterHalo: return "Recessed day-progress halo & check core"
        case .eclipseDisc: return "Floating matte check-circle with rim light"
        case .progressionMonolith: return "Stepped tactile plates with linear seam"
        case .horizonIsland: return "Dynamic Island spotlight over check mark"
        case .horologyAperture: return "24-hour machined dial & check catchlight"
        }
    }
}

/// Curated lighting and surface themes for the selectable Taskaty app icon.
public enum AppIconTheme: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case obsidianWhite
    case midnightIce
    case warmIvory
    case brushedTitanium
    case nocturneChampagne
    case stealthMatte

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .obsidianWhite: return "Obsidian White"
        case .midnightIce: return "Midnight Ice"
        case .warmIvory: return "Warm Ivory"
        case .brushedTitanium: return "Brushed Titanium"
        case .nocturneChampagne: return "Champagne"
        case .stealthMatte: return "Stealth Matte"
        }
    }
}

/// Persistent app icon selection applied dynamically to the Dock and in-app brand marks.
public struct AppIconConfig: Codable, Equatable, Hashable, Sendable {
    public var concept: AppIconConcept
    public var theme: AppIconTheme

    public init(
        concept: AppIconConcept = .perimeterHalo,
        theme: AppIconTheme = .obsidianWhite
    ) {
        self.concept = concept
        self.theme = theme
    }

    private enum CodingKeys: String, CodingKey {
        case concept
        case theme
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.concept = try container.decodeIfPresent(AppIconConcept.self, forKey: .concept) ?? .perimeterHalo
        self.theme = try container.decodeIfPresent(AppIconTheme.self, forKey: .theme) ?? .obsidianWhite
    }
}

/// Persistent user preferences shared across Main Window, Dynamic Island, and Menu Bar.
public struct AppSettings: Codable, Equatable, Hashable, Sendable {
    public var themeMode: ThemeMode
    public var accentLight: AccentLight
    public var sidebarPosition: SidebarPosition
    public var language: AppLanguage
    public var userICode: String
    /// Interval in hours for periodic Dynamic Island check-in popups (`0` disables periodic popups).
    public var islandPopupIntervalHours: Double
    public var islandHoverEnabled: Bool
    public var preMidnightAlertEnabled: Bool
    /// Hours prior to local 12:00 AM that trigger the "Switch to 24h?" prompt (default `3.0`).
    public var preMidnightThresholdHours: Double
    public var launchAtLogin: Bool
    public var userDisplayName: String
    public var profileAvatar: ProfileAvatarConfig
    public var appIcon: AppIconConfig
    /// Enables editorial serif typography for main window greetings and titles.
    public var editorialSerifEnabled: Bool
    /// Local calendar day key (`YYYY-MM-DD`) for which the Morning Rollover pill was dismissed.
    public var dismissedRolloverDayKey: String?

    /// Maximum character length allowed for `userDisplayName`.
    public static let maxUserDisplayNameLength: Int = 60

    /// Preset options for the periodic Dynamic Island popup interval (in hours). `0` = Off.
    public static let presetPopupIntervals: [Double] = [0, 0.5, 1, 2, 3, 4, 6, 8, 12]

    /// Generates a unique, human-readable `TSK-XXXX-XX` invite code using unambiguous characters.
    public static func generateICode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let partA = String((0..<4).map { _ in alphabet.randomElement()! })
        let partB = String((0..<2).map { _ in alphabet.randomElement()! })
        return "TSK-\(partA)-\(partB)"
    }

    public static var defaultUserDisplayName: String {
        let name = NSFullUserName().trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "You" : name
    }

    public init(
        themeMode: ThemeMode = .dark,
        accentLight: AccentLight = .white,
        sidebarPosition: SidebarPosition = .left,
        language: AppLanguage = .english,
        userICode: String = AppSettings.generateICode(),
        islandPopupIntervalHours: Double = 1.0,
        islandHoverEnabled: Bool = true,
        preMidnightAlertEnabled: Bool = true,
        preMidnightThresholdHours: Double = DayProgressCalculator.defaultPreMidnightThresholdHours,
        launchAtLogin: Bool = false,
        userDisplayName: String = AppSettings.defaultUserDisplayName,
        profileAvatar: ProfileAvatarConfig = ProfileAvatarConfig(),
        appIcon: AppIconConfig = AppIconConfig(),
        editorialSerifEnabled: Bool = true,
        dismissedRolloverDayKey: String? = nil
    ) {
        self.themeMode = themeMode
        self.accentLight = accentLight
        self.sidebarPosition = sidebarPosition
        self.language = language
        let trimmedCode = userICode.trimmingCharacters(in: .whitespacesAndNewlines)
        self.userICode = trimmedCode.isEmpty ? Self.generateICode() : trimmedCode
        self.islandPopupIntervalHours = max(0, islandPopupIntervalHours)
        self.islandHoverEnabled = islandHoverEnabled
        self.preMidnightAlertEnabled = preMidnightAlertEnabled
        self.preMidnightThresholdHours = max(0.5, preMidnightThresholdHours)
        self.launchAtLogin = launchAtLogin
        self.userDisplayName = userDisplayName
        self.profileAvatar = profileAvatar
        self.appIcon = appIcon
        self.editorialSerifEnabled = editorialSerifEnabled
        self.dismissedRolloverDayKey = dismissedRolloverDayKey
    }

    /// Human-readable label for `islandPopupIntervalHours`.
    public var islandPopupIntervalLabel: String {
        Self.label(forPopupIntervalHours: islandPopupIntervalHours, language: language)
    }

    /// Formats an interval in hours for settings pickers.
    public static func label(forPopupIntervalHours hours: Double, language: AppLanguage = .english) -> String {
        switch language {
        case .english:
            if hours <= 0 { return "Off" }
            if hours < 1 {
                let mins = Int((hours * 60).rounded())
                return "Every \(mins)m"
            }
            if hours.rounded() == hours {
                let intHours = Int(hours)
                return intHours == 1 ? "Every 1 hour" : "Every \(intHours) hours"
            }
            return String(format: "Every %.1f hours", hours)
        case .arabic:
            if hours <= 0 { return "إيقاف" }
            if hours < 1 {
                let mins = Int((hours * 60).rounded())
                return "كل \(mins) د"
            }
            if hours.rounded() == hours {
                let intHours = Int(hours)
                if intHours == 1 { return "كل ساعة" }
                if intHours == 2 { return "كل ساعتين" }
                return "كل \(intHours) ساعات"
            }
            return String(format: "كل %.1f ساعة", hours)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case themeMode
        case accentLight
        case sidebarPosition
        case language
        case userICode
        case islandPopupIntervalHours
        case islandHoverEnabled
        case preMidnightAlertEnabled
        case preMidnightThresholdHours
        case launchAtLogin
        case userDisplayName
        case profileAvatar
        case appIcon
        case editorialSerifEnabled
        case dismissedRolloverDayKey
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.themeMode = try container.decodeIfPresent(ThemeMode.self, forKey: .themeMode) ?? .dark
        self.accentLight = try container.decodeIfPresent(AccentLight.self, forKey: .accentLight) ?? .white
        self.sidebarPosition = try container.decodeIfPresent(SidebarPosition.self, forKey: .sidebarPosition) ?? .left
        self.language = try container.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .english
        let decodedCode = (try container.decodeIfPresent(String.self, forKey: .userICode))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.userICode = decodedCode.isEmpty ? Self.generateICode() : decodedCode
        let rawInterval = try container.decodeIfPresent(Double.self, forKey: .islandPopupIntervalHours) ?? 1.0
        self.islandPopupIntervalHours = max(0, rawInterval)
        self.islandHoverEnabled = try container.decodeIfPresent(Bool.self, forKey: .islandHoverEnabled) ?? true
        self.preMidnightAlertEnabled = try container.decodeIfPresent(Bool.self, forKey: .preMidnightAlertEnabled) ?? true
        let rawThreshold = try container.decodeIfPresent(Double.self, forKey: .preMidnightThresholdHours)
            ?? DayProgressCalculator.defaultPreMidnightThresholdHours
        self.preMidnightThresholdHours = max(0.5, rawThreshold)
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.userDisplayName = try container.decodeIfPresent(String.self, forKey: .userDisplayName)
            ?? Self.defaultUserDisplayName
        self.profileAvatar = try container.decodeIfPresent(ProfileAvatarConfig.self, forKey: .profileAvatar)
            ?? ProfileAvatarConfig()
        self.appIcon = try container.decodeIfPresent(AppIconConfig.self, forKey: .appIcon)
            ?? AppIconConfig()
        self.editorialSerifEnabled = try container.decodeIfPresent(Bool.self, forKey: .editorialSerifEnabled) ?? true
        self.dismissedRolloverDayKey = try container.decodeIfPresent(String.self, forKey: .dismissedRolloverDayKey)
    }
}
