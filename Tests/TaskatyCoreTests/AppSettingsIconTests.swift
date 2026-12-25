import Foundation
import Testing
@testable import TaskatyCore

@Suite("AppSettings Icon & Display Name")
struct AppSettingsIconTests {
    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskatyIconConfigTests-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("Default AppIconConfig is .perimeterHalo + .obsidianWhite")
    func defaultAppIconConfig() {
        let config = AppIconConfig()
        #expect(config.concept == .perimeterHalo)
        #expect(config.theme == .obsidianWhite)

        let settings = AppSettings()
        #expect(settings.appIcon == AppIconConfig(concept: .perimeterHalo, theme: .obsidianWhite))
    }

    @Test("All 5 AppIconConcept × 6 AppIconTheme combinations round-trip cleanly through JSON")
    func allConceptAndThemeCombinationsRoundTrip() throws {
        #expect(AppIconConcept.allCases.count == 5)
        #expect(AppIconTheme.allCases.count == 6)

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for concept in AppIconConcept.allCases {
            #expect(!concept.displayName.isEmpty)
            #expect(!concept.subtitle.isEmpty)
            for theme in AppIconTheme.allCases {
                #expect(!theme.displayName.isEmpty)
                let original = AppIconConfig(concept: concept, theme: theme)
                let data = try encoder.encode(original)
                let decoded = try decoder.decode(AppIconConfig.self, from: data)
                #expect(decoded == original)
            }
        }
    }

    @Test("Legacy AppSettings JSON without appIcon decodes to .perimeterHalo + .obsidianWhite")
    func legacyJSONWithoutAppIconDecodesToDefaults() throws {
        let legacyJSON = Data("""
        {
          "themeMode": "light",
          "accentLight": "iceBlue",
          "sidebarPosition": "left",
          "islandPopupIntervalHours": 3.0,
          "islandHoverEnabled": false,
          "preMidnightAlertEnabled": true,
          "preMidnightThresholdHours": 3.0,
          "launchAtLogin": false,
          "userDisplayName": "Maya"
        }
        """.utf8)

        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        #expect(decoded.themeMode == .light)
        #expect(decoded.userDisplayName == "Maya")
        #expect(decoded.appIcon.concept == .perimeterHalo)
        #expect(decoded.appIcon.theme == .obsidianWhite)
    }

    @Test("TaskStore updateAppIcon, updateUserDisplayName, and effectiveDisplayName persist cleanly")
    @MainActor
    func taskStoreIconAndDisplayNameLifecycle() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, startTimers: false)

        // Default icon
        #expect(store.settings.appIcon == AppIconConfig(concept: .perimeterHalo, theme: .obsidianWhite))

        // Update icon and verify reload
        let customIcon = AppIconConfig(concept: .horologyAperture, theme: .midnightIce)
        store.updateAppIcon(customIcon)
        #expect(store.settings.appIcon == customIcon)

        // Trim whitespace & enforce max length
        store.updateUserDisplayName("   Eslam Omar   ")
        #expect(store.settings.userDisplayName == "Eslam Omar")
        #expect(store.effectiveDisplayName == "Eslam Omar")

        let overlong = String(repeating: "A", count: 80)
        store.updateUserDisplayName(overlong)
        #expect(store.settings.userDisplayName.count == AppSettings.maxUserDisplayNameLength)
        #expect(store.effectiveDisplayName.count == AppSettings.maxUserDisplayNameLength)

        // Reload from disk preserves icon & name
        let reloaded = TaskStore(persistence: persistence, startTimers: false)
        #expect(reloaded.settings.appIcon == customIcon)
        #expect(reloaded.settings.userDisplayName.count == AppSettings.maxUserDisplayNameLength)

        // Empty / whitespace name falls back cleanly in effectiveDisplayName
        reloaded.updateUserDisplayName("   \n\t  ")
        #expect(reloaded.settings.userDisplayName.isEmpty)
        #expect(reloaded.effectiveDisplayName == AppSettings.defaultUserDisplayName)
    }

    @Test("Default sidebar is .left, default language is .english, EN/AR & Dark Light labels resolve accurately")
    func defaultsLanguageAndAccentLabels() throws {
        let settings = AppSettings()
        #expect(settings.sidebarPosition == .left)
        #expect(settings.language == .english)
        #expect(AppLanguage.allCases == [.english, .arabic])
        #expect(settings.userICode.hasPrefix("TSK-"))
        #expect(settings.userICode.count == 11)

        // Theme- and language-aware AccentLight display names (label-only change in Light Mode)
        #expect(AccentLight.white.displayName(for: .dark, language: .english) == "White Light")
        #expect(AccentLight.white.displayName(for: .light, language: .english) == "Dark Light")
        #expect(AccentLight.iceBlue.displayName(for: .dark, language: .english) == "Ice Blue")
        #expect(AccentLight.iceBlue.displayName(for: .light, language: .english) == "Ice Blue")

        #expect(AccentLight.white.displayName(for: .dark, language: .arabic) == "إضاءة بيضاء")
        #expect(AccentLight.white.displayName(for: .light, language: .arabic) == "إضاءة داكنة")
        #expect(AccentLight.iceBlue.displayName(for: .dark, language: .arabic) == "أزرق جليدي")

        // JSON round-trip preserves language & userICode
        var custom = AppSettings(sidebarPosition: .right, language: .arabic, userICode: "TSK-7K9M-42")
        custom.accentLight = .white
        let data = try JSONEncoder().encode(custom)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded.sidebarPosition == .right)
        #expect(decoded.language == .arabic)
        #expect(decoded.userICode == "TSK-7K9M-42")

        // Legacy JSON missing language/userICode defaults cleanly
        let legacy = Data(#"{"themeMode":"light"}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: legacy)
        #expect(decodedLegacy.sidebarPosition == .left)
        #expect(decodedLegacy.language == .english)
        #expect(decodedLegacy.userICode.hasPrefix("TSK-"))
    }
}
