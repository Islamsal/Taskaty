import Foundation
import Testing
@testable import TaskatyCore

/// Thread-safe mutable clock for deterministic time-travel testing.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: Date

    init(_ initial: Date) {
        self._now = initial
    }

    var now: Date {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _now
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _now = newValue
        }
    }
}

@Suite("TaskStore")
@MainActor
struct TaskStoreTests {
    private let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func makeDate(
        year: Int = 2026,
        month: Int = 6,
        day: Int = 15,
        hour: Int,
        minute: Int = 0,
        second: Int = 0
    ) -> Date {
        let components = DateComponents(
            calendar: utcCalendar,
            timeZone: utcCalendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )
        return utcCalendar.date(from: components)!
    }

    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func makeStore(tempDir: URL, clock: TestClock) -> TaskStore {
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        return TaskStore(
            persistence: persistence,
            calendar: utcCalendar,
            nowProvider: { clock.now },
            startTimers: false
        )
    }

    @Test("Default task creation auto-starts with .thisDay and next midnight deadline")
    func defaultTaskAutoStartsWithThisDay() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let morning = makeDate(day: 15, hour: 9, minute: 15)
        let clock = TestClock(morning)
        let store = makeStore(tempDir: tempDir, clock: clock)

        let task = try #require(store.addTask(title: "  Write architecture doc  "))
        #expect(task.title == "Write architecture doc")
        #expect(task.period == .thisDay)
        #expect(task.createdAt == morning)
        #expect(task.expirationDate(calendar: utcCalendar) == makeDate(day: 16, hour: 0, minute: 0))
        #expect(!task.isCompleted)
        #expect(store.activePreMidnightPrompt == nil)
        #expect(store.tasks.count == 1)

        // Whitespace-only title is ignored
        #expect(store.addTask(title: "   \n  ") == nil)
        #expect(store.tasks.count == 1)
    }

    @Test("Midnight reset archives .thisDay tasks at 00:00:00 while preserving .twentyFourHours and .customHours")
    func midnightResetArchivesThisDayOnly() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let evening = makeDate(day: 15, hour: 18, minute: 0)
        let clock = TestClock(evening)
        let store = makeStore(tempDir: tempDir, clock: clock)

        let thisDayTask = try #require(store.addTask(title: "Today's errand", period: .thisDay))
        let twentyFourHourTask = try #require(store.addTask(title: "Cross-midnight sprint", period: .twentyFourHours))
        let customTask = try #require(store.addTask(title: "8h custom window", period: .customHours(8)))

        // At 23:59:59, all three remain active
        clock.now = makeDate(day: 15, hour: 23, minute: 59, second: 59)
        #expect(store.performExpirationSweep().isEmpty)
        #expect(store.tasks.count == 3)

        // At 00:00:00 next day, `.thisDay` expires & archives; `.twentyFourHours` & `.customHours(8)` stay active!
        let midnight = makeDate(day: 16, hour: 0, minute: 0, second: 0)
        clock.now = midnight
        var expiredFromCallback: [TaskItem] = []
        store.onTasksExpired = { expiredFromCallback = $0 }

        let expiredAtMidnight = store.performExpirationSweep()
        #expect(expiredAtMidnight.map(\.id) == [thisDayTask.id])
        #expect(expiredFromCallback.map(\.id) == [thisDayTask.id])
        #expect(store.tasks.map(\.id) == [twentyFourHourTask.id, customTask.id])
        #expect(store.archivedTasks.map(\.id) == [thisDayTask.id])
        #expect(store.archivedTasks.first?.archivedAt == midnight)

        // At 02:00:00 (8h after 18:00), customTask expires; twentyFourHourTask stays alive
        clock.now = makeDate(day: 16, hour: 2, minute: 0, second: 0)
        let expiredAt2AM = store.performExpirationSweep()
        #expect(expiredAt2AM.map(\.id) == [customTask.id])
        #expect(store.tasks.map(\.id) == [twentyFourHourTask.id])

        // At 18:00:00 next day (+24h), twentyFourHourTask expires
        clock.now = makeDate(day: 16, hour: 18, minute: 0, second: 0)
        let expiredAt24h = store.performExpirationSweep()
        #expect(expiredAt24h.map(\.id) == [twentyFourHourTask.id])
        #expect(store.tasks.isEmpty)
        #expect(store.archivedTasks.count == 3)
    }

    @Test("Pre-midnight prompt triggers within 3h and switchTaskTo24h preserves createdAt and survives midnight")
    func preMidnightPromptAndSwitchTo24h() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let lateEvening = makeDate(day: 15, hour: 21, minute: 30, second: 0) // 2h 30m before midnight
        let clock = TestClock(lateEvening)
        let store = makeStore(tempDir: tempDir, clock: clock)

        var receivedPrompt: PreMidnightPrompt?
        store.onPreMidnightPrompt = { receivedPrompt = $0 }

        let lateTask = try #require(store.addTask(title: "Late-night deep work", period: .thisDay))

        let prompt = try #require(store.activePreMidnightPrompt)
        #expect(prompt.taskId == lateTask.id)
        #expect(prompt.taskTitle == "Late-night deep work")
        #expect(prompt.formattedRemaining == "2h 30m")
        #expect(receivedPrompt == prompt)

        // Switch to 24h: preserves createdAt, clears prompt, survives midnight!
        store.switchTaskTo24h(taskId: lateTask.id)
        #expect(store.activePreMidnightPrompt == nil)
        #expect(store.tasks.first?.period == .twentyFourHours)
        #expect(store.tasks.first?.createdAt == lateEvening)

        // Advance past midnight -> task MUST still be active
        clock.now = makeDate(day: 16, hour: 0, minute: 5, second: 0)
        #expect(store.performExpirationSweep().isEmpty)
        #expect(store.tasks.map(\.id) == [lateTask.id])

        // Advance to +24h -> now expires
        clock.now = makeDate(day: 16, hour: 21, minute: 30, second: 0)
        let expiredAfter24h = store.performExpirationSweep()
        #expect(expiredAfter24h.map(\.id) == [lateTask.id])
    }

    @Test("Pre-midnight prompt respects disabled setting and non-.thisDay period")
    func preMidnightPromptRespectsSettings() {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let lateEvening = makeDate(day: 15, hour: 22, minute: 0)
        let clock = TestClock(lateEvening)
        let store = makeStore(tempDir: tempDir, clock: clock)

        _ = store.addTask(title: "Already 24h", period: .twentyFourHours)
        #expect(store.activePreMidnightPrompt == nil)

        store.updateSettings { $0.preMidnightAlertEnabled = false }
        _ = store.addTask(title: "Quiet late task", period: .thisDay)
        #expect(store.activePreMidnightPrompt == nil)
    }

    @Test("Progression task conversion, out-of-order manual toggling, fraction, add/edit/reorder/delete")
    func progressionTaskLifecycle() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let noon = makeDate(day: 15, hour: 12, minute: 0)
        let clock = TestClock(noon)
        let store = makeStore(tempDir: tempDir, clock: clock)

        let task = try #require(store.addTask(title: "Release build"))
        #expect(!task.isProgression)
        #expect(task.progressionFraction == 0.0)

        store.convertToProgression(taskId: task.id, initialSteps: ["Compile", "Test", "Sign"])
        let converted = try #require(store.tasks.first)
        #expect(converted.isProgression)
        #expect(converted.steps.map(\.title) == ["Compile", "Test", "Sign"])
        #expect(converted.currentActiveStep?.title == "Compile")
        #expect(converted.nextStep?.title == "Test")
        #expect(abs(converted.progressionFraction - 0.0) < 0.0001)

        // Toggle step 2 ("Sign") OUT OF ORDER
        let step0 = converted.steps[0].id
        let step1 = converted.steps[1].id
        let step2 = converted.steps[2].id
        store.toggleProgressionStep(taskId: task.id, stepId: step2)

        #expect(store.tasks[0].completedStepCount == 1)
        #expect(abs(store.tasks[0].progressionFraction - (1.0 / 3.0)) < 0.0001)
        #expect(!store.tasks[0].isCompleted)
        #expect(store.tasks[0].currentActiveStep?.title == "Compile")
        #expect(store.tasks[0].nextStep?.title == "Test")

        // Complete remaining steps -> parent auto-completes!
        store.toggleProgressionStep(taskId: task.id, stepId: step0)
        store.toggleProgressionStep(taskId: task.id, stepId: step1)
        #expect(store.tasks[0].completedStepCount == 3)
        #expect(abs(store.tasks[0].progressionFraction - 1.0) < 0.0001)
        #expect(store.tasks[0].isCompleted)
        #expect(store.tasks[0].completedAt != nil)
        #expect(store.tasks[0].currentActiveStep == nil)

        // Uncheck step 1 -> parent automatically becomes incomplete again
        store.toggleProgressionStep(taskId: task.id, stepId: step1)
        #expect(!store.tasks[0].isCompleted)
        #expect(store.tasks[0].completedAt == nil)
        #expect(store.tasks[0].currentActiveStep?.title == "Test")

        // Add, edit, reorder, delete step
        let addedStep = try #require(store.addProgressionStep(taskId: task.id, title: "Notarize", iconName: "checkmark.seal"))
        #expect(store.tasks[0].steps.count == 4)

        store.updateProgressionStep(taskId: task.id, stepId: addedStep.id, title: "Notarize & Ship")
        #expect(store.tasks[0].steps.last?.title == "Notarize & Ship")

        store.reorderProgressionSteps(taskId: task.id, fromOffsets: IndexSet(integer: 3), toOffset: 0)
        #expect(store.tasks[0].steps.first?.title == "Notarize & Ship")

        store.deleteProgressionStep(taskId: task.id, stepId: addedStep.id)
        #expect(store.tasks[0].steps.count == 3)

        // Convert back to normal task
        store.convertToNormalTask(taskId: task.id)
        #expect(!store.tasks[0].isProgression)
    }

    @Test("Sleep/wake overnight expiration sweep and persistence reload")
    func sleepWakeExpirationSweep() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let day1Afternoon = makeDate(day: 15, hour: 14, minute: 0)
        let clock = TestClock(day1Afternoon)
        let store = makeStore(tempDir: tempDir, clock: clock)

        let dayTask = try #require(store.addTask(title: "Day 1 focus", period: .thisDay))
        let rollingTask = try #require(store.addTask(title: "24h rolling", period: .twentyFourHours))

        // MacBook sleeps overnight and wakes Day 2 at 08:30 AM
        clock.now = makeDate(day: 16, hour: 8, minute: 30)
        let expired = store.performExpirationSweep()

        #expect(expired.map(\.id) == [dayTask.id])
        #expect(store.tasks.map(\.id) == [rollingTask.id])
        #expect(store.archivedTasks.map(\.id) == [dayTask.id])
        #expect(abs(store.dayProgress - (8.5 / 24.0)) < 0.001)

        // Re-initializing a fresh store from the same persisted file loads the exact swept state
        let reloadedStore = makeStore(tempDir: tempDir, clock: clock)
        #expect(reloadedStore.tasks.map(\.id) == [rollingTask.id])
        #expect(reloadedStore.archivedTasks.map(\.id) == [dayTask.id])
    }

    @Test("Restore archived task and persist settings across reloads")
    func restoreArchivedTaskAndSettingsPersistence() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let day1 = makeDate(day: 15, hour: 16, minute: 0)
        let clock = TestClock(day1)
        let store = makeStore(tempDir: tempDir, clock: clock)

        let task = try #require(store.addTask(title: "Draft newsletter", period: .thisDay))
        store.updateSettings { settings in
            settings.themeMode = .light
            settings.accentLight = .iceBlue
            settings.islandPopupIntervalHours = 3.0
        }

        clock.now = makeDate(day: 16, hour: 9, minute: 0)
        _ = store.performExpirationSweep()
        #expect(store.tasks.isEmpty)
        #expect(store.archivedTasks.count == 1)

        let restored = try #require(store.restoreArchivedTask(taskId: task.id, period: .twentyFourHours))
        #expect(restored.period == .twentyFourHours)
        #expect(restored.createdAt == clock.now)
        #expect(store.tasks.count == 1)
        #expect(store.archivedTasks.isEmpty)

        let reloaded = makeStore(tempDir: tempDir, clock: clock)
        #expect(reloaded.settings.themeMode == .light)
        #expect(reloaded.settings.accentLight == .iceBlue)
        #expect(reloaded.settings.islandPopupIntervalHours == 3.0)
        #expect(reloaded.tasks.count == 1)
    }
}
