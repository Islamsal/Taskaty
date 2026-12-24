import Foundation
import Testing
@testable import TaskatyCore

private final class PredictionTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: Date

    init(_ initial: Date) { self._now = initial }

    var now: Date {
        get { lock.lock(); defer { lock.unlock() }; return _now }
        set { lock.lock(); defer { lock.unlock() }; _now = newValue }
    }
}

@Suite("TaskPredictionEngine & Title History")
struct TaskPredictionEngineTests {
    private let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func makeDate(day: Int, hour: Int = 10, minute: Int = 0) -> Date {
        utcCalendar.date(from: DateComponents(
            calendar: utcCalendar,
            timeZone: utcCalendar.timeZone,
            year: 2026,
            month: 12,
            day: day,
            hour: hour,
            minute: minute
        ))!
    }

    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskatyPredictionTests-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("Cold start predicts nothing for any input")
    func coldStartReturnsNil() {
        let now = makeDate(day: 1)
        #expect(TaskPredictionEngine.predict(for: "", history: [], now: now) == nil)
        #expect(TaskPredictionEngine.predict(for: "w", history: [], now: now) == nil)
        #expect(TaskPredictionEngine.predict(for: "Review", history: [], now: now) == nil)
    }

    @Test("Learns on Day 1, survives midnight reset, predicts on Day 2 from first letter or series")
    @MainActor
    func learnsAcrossMidnightReset() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clock = PredictionTestClock(makeDate(day: 1, hour: 10))
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, calendar: utcCalendar, nowProvider: { clock.now }, startTimers: false)

        // First time: predicts nothing!
        #expect(store.predictTaskTitle(for: "w") == nil)
        #expect(store.predictTaskTitle(for: "Workout") == nil)

        // Day 1: user creates "Workout"
        _ = store.addTask(title: "Workout", period: .thisDay)
        #expect(store.titleHistory.count == 1)

        // Midnight rollover clears active `.thisDay` tasks, while titleHistory MUST survive!
        clock.now = makeDate(day: 2, hour: 9)
        let expired = store.performExpirationSweep()
        #expect(expired.count == 1)
        #expect(store.tasks.isEmpty)

        // Day 2: typing "w" or "wo" predicts "Workout"
        let pred1 = try #require(store.predictTaskTitle(for: "w"))
        #expect(pred1.typedPrefix == "w")
        #expect(pred1.ghostSuffix == "orkout")
        #expect(pred1.fullTitle == "workout")
        #expect(pred1.canonicalTitle == "Workout")

        let pred2 = try #require(store.predictTaskTitle(for: "Wo"))
        #expect(pred2.typedPrefix == "Wo")
        #expect(pred2.ghostSuffix == "rkout")
        #expect(pred2.fullTitle == "Workout")
        #expect(pred2.canonicalTitle == "Workout")

        // Reloading store from disk keeps learned prediction history
        let reloaded = TaskStore(persistence: persistence, calendar: utcCalendar, nowProvider: { clock.now }, startTimers: false)
        let predAfterReload = try #require(reloaded.predictTaskTitle(for: "wor"))
        #expect(predAfterReload.ghostSuffix == "kout")
        #expect(predAfterReload.canonicalTitle == "Workout")

        // Clearing history resets to cold start
        reloaded.clearTitleHistory()
        #expect(reloaded.predictTaskTitle(for: "w") == nil)
    }

    @Test("Preserves trailing spaces and returns nil for exact full match")
    func preservesTrailingSpaceAndSkipsExactMatch() throws {
        var history: [TaskTitleHistoryEntry] = []
        let now = makeDate(day: 5)
        TaskPredictionEngine.record(title: "Review PRs", at: now, into: &history)

        let withSpace = try #require(TaskPredictionEngine.predict(for: "review ", history: history, now: now))
        #expect(withSpace.typedPrefix == "review ")
        #expect(withSpace.ghostSuffix == "PRs")
        #expect(withSpace.fullTitle == "review PRs")
        #expect(withSpace.canonicalTitle == "Review PRs")

        // Exact full match (case-insensitive) must NOT show a ghost shadow
        #expect(TaskPredictionEngine.predict(for: "Review PRs", history: history, now: now) == nil)
        #expect(TaskPredictionEngine.predict(for: "review prs", history: history, now: now) == nil)
        #expect(TaskPredictionEngine.predict(for: "   ", history: history, now: now) == nil)
    }

    @Test("Ranks candidates by frequency plus recency and updates casing")
    func ranksByFrequencyAndRecency() throws {
        var history: [TaskTitleHistoryEntry] = []
        let day1 = makeDate(day: 1)
        let day3 = makeDate(day: 3)
        let day4 = makeDate(day: 4)
        let day20 = makeDate(day: 20)

        TaskPredictionEngine.record(title: "Daily standup", at: day1, into: &history)
        TaskPredictionEngine.record(title: "Draft report", at: day1, into: &history)
        TaskPredictionEngine.record(title: "Draft report", at: day3, into: &history)
        TaskPredictionEngine.record(title: "draft report", at: day4, into: &history)

        let best = try #require(TaskPredictionEngine.predict(for: "d", history: history, now: day4))
        #expect(best.canonicalTitle == "draft report")
        #expect(history.first(where: { $0.normalizedKey == "draft report" })?.useCount == 3)

        // Newer entry within 1 day beats an older single-use entry on tie
        var tieHistory: [TaskTitleHistoryEntry] = []
        TaskPredictionEngine.record(title: "Email Alex", at: day1, into: &tieHistory)
        TaskPredictionEngine.record(title: "Email Jordan", at: day20, into: &tieHistory)
        let tieBest = try #require(TaskPredictionEngine.predict(for: "email ", history: tieHistory, now: day20))
        #expect(tieBest.canonicalTitle == "Email Jordan")
    }

    @Test("seedDemoTasks does not pollute predictive history")
    @MainActor
    func seedDemoTasksDoesNotPolluteHistory() {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TaskStore(persistence: PersistenceManager(baseDirectoryURL: tempDir), startTimers: false)
        store.seedDemoTasks()
        #expect(!store.tasks.isEmpty)
        #expect(store.titleHistory.isEmpty)
        #expect(store.predictTaskTitle(for: "f") == nil)
    }

    @Test("PersistenceManager round-trips titleHistory and decodes legacy JSON cleanly")
    func persistenceRoundTripAndLegacyDecoding() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = PersistenceManager(baseDirectoryURL: tempDir)
        let stamp = Date(timeIntervalSince1970: 1_780_000_000)
        let entry = TaskTitleHistoryEntry(
            normalizedKey: "morning workout",
            title: "Morning workout",
            useCount: 4,
            firstUsedAt: stamp,
            lastUsedAt: stamp.addingTimeInterval(86_400)
        )
        let state = PersistedState(titleHistory: [entry], lastSavedAt: stamp)
        try manager.save(state)
        let loaded = manager.load()
        #expect(loaded.titleHistory == [entry])

        // Legacy state.json without titleHistory key
        let legacyData = Data(#"{"schemaVersion":1,"tasks":[],"archivedTasks":[],"settings":{"themeMode":"dark"}}"#.utf8)
        let decoded = try JSONDecoder().decode(PersistedState.self, from: legacyData)
        #expect(decoded.titleHistory.isEmpty)
    }
}
