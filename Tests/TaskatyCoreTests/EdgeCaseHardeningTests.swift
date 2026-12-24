import Foundation
import Testing
@testable import TaskatyCore

@Suite("Edge-Case Hardening")
struct EdgeCaseHardeningTests {
    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskatyHardeningTests-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("Corrupted state.json creates forensic backup and recovers cleanly")
    func corruptedStateJSONPreservesBackupAndRecovers() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let manager = PersistenceManager(baseDirectoryURL: tempDir)
        let corruptPayload = Data("{ truncated json [[[".utf8)
        try corruptPayload.write(to: manager.stateFileURL)

        let recovered = manager.load()
        #expect(recovered.tasks.isEmpty)
        #expect(recovered.settings.themeMode == .dark)

        let entries = try FileManager.default.contentsOfDirectory(
            at: tempDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        let backups = entries.filter { $0.lastPathComponent.hasPrefix("state.corrupt.") }
        #expect(backups.count == 1)
        #expect(try Data(contentsOf: backups[0]) == corruptPayload)
    }

    @Test("Backward clock skew does not falsely expire tasks and dayProgress stays clamped")
    @MainActor
    func backwardClockSkewSafety() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, nowProvider: { now }, startTimers: false)

        let task = try #require(store.addTask(title: "Clock skew resilient", period: .thisDay))

        // Simulate system clock jumping 5 hours backward before task.createdAt
        let skewedPast = now.addingTimeInterval(-5 * 3600)
        let expired = store.performExpirationSweep(now: skewedPast)
        #expect(expired.isEmpty)
        #expect(store.tasks.map(\.id) == [task.id])
        #expect(store.dayProgress >= 0.0 && store.dayProgress <= 1.0)
    }

    @Test("Duplicate task IDs in persisted state.json are deduplicated on load")
    @MainActor
    func deduplicatesTaskIDsOnLoad() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let sharedID = UUID()
        let t1 = TaskItem(id: sharedID, title: "First", sortOrder: 0)
        let t2 = TaskItem(id: sharedID, title: "Duplicate", sortOrder: 1)
        try persistence.save(PersistedState(tasks: [t1, t2]))

        let store = TaskStore(persistence: persistence, startTimers: false)
        #expect(store.tasks.count == 1)
        #expect(store.tasks.first?.title == "First")
    }
}
