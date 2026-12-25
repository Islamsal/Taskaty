import Foundation
import Testing
@testable import TaskatyCore

@Suite("PersistenceManager")
struct PersistenceManagerTests {
    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskatyCoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("Atomic JSON persistence round-trip")
    func atomicJSONRoundTrip() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = PersistenceManager(baseDirectoryURL: tempDir)
        let createdAt = Date(timeIntervalSince1970: 1_780_000_000)
        let archivedAt = Date(timeIntervalSince1970: 1_780_050_000)

        let step1 = ProgressionStep(
            title: "Draft spec",
            isCompleted: true,
            completedAt: createdAt.addingTimeInterval(600),
            iconName: "doc.text"
        )
        let step2 = ProgressionStep(title: "Implement core", isCompleted: false, iconName: "hammer")

        let activeTask = TaskItem(
            title: "Ship Taskaty",
            isCompleted: false,
            createdAt: createdAt,
            period: .customHours(12),
            isProgression: true,
            steps: [step1, step2],
            sortOrder: 0
        )
        let archivedTask = TaskItem(
            title: "Yesterday's task",
            isCompleted: true,
            completedAt: createdAt.addingTimeInterval(1200),
            createdAt: createdAt,
            period: .thisDay,
            sortOrder: 0,
            archivedAt: archivedAt
        )
        let settings = AppSettings(
            themeMode: .light,
            accentLight: .iceBlue,
            sidebarPosition: .left,
            islandPopupIntervalHours: 2.0,
            islandHoverEnabled: false,
            preMidnightAlertEnabled: true,
            preMidnightThresholdHours: 3.0,
            launchAtLogin: false,
            userDisplayName: "Alex"
        )

        let saved = PersistedState(
            tasks: [activeTask],
            archivedTasks: [archivedTask],
            settings: settings,
            lastSavedAt: archivedAt
        )

        try manager.save(saved)
        #expect(FileManager.default.fileExists(atPath: manager.stateFileURL.path))

        let loaded = manager.load()
        #expect(loaded == saved)
    }

    @Test("Prunes archived tasks older than 7 days")
    func prunesArchivedTasksOlderThanSevenDays() {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let manager = PersistenceManager(baseDirectoryURL: tempDir)

        let reference = Date(timeIntervalSince1970: 1_780_000_000)
        let recent = TaskItem(
            title: "3 days ago",
            createdAt: reference.addingTimeInterval(-3 * 86_400),
            archivedAt: reference.addingTimeInterval(-3 * 86_400)
        )
        let old = TaskItem(
            title: "9 days ago",
            createdAt: reference.addingTimeInterval(-9 * 86_400),
            archivedAt: reference.addingTimeInterval(-9 * 86_400)
        )

        let pruned = manager.pruneOldArchivedTasks([recent, old], referenceDate: reference, calendar: cal)
        #expect(pruned.map(\.id) == [recent.id])
    }

    @Test("AppSettings backwards-compatible JSON decoding")
    func appSettingsBackwardsCompatibleDecoding() throws {
        let minimalJSON = Data(#"{"themeMode":"dark"}"#.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: minimalJSON)
        #expect(decoded.themeMode == .dark)
        #expect(decoded.accentLight == .white)
        #expect(decoded.sidebarPosition == .left)
        #expect(decoded.language == .english)
        #expect(decoded.userICode.hasPrefix("TSK-"))
        #expect(decoded.islandPopupIntervalHours == 1.0)
        #expect(decoded.islandHoverEnabled)
        #expect(decoded.preMidnightAlertEnabled)
        #expect(decoded.preMidnightThresholdHours == 3.0)
        #expect(!decoded.launchAtLogin)
    }
}
