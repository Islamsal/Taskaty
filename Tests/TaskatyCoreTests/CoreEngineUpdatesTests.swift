import Foundation
import Testing
@testable import TaskatyCore

private final class MutableTestClock: @unchecked Sendable {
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

@Suite("Core Engine Updates — Antho, Focus Session & Morning Rollover")
@MainActor
struct CoreEngineUpdatesTests {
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
            .appendingPathComponent("CoreEngineUpdatesTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func makeStore(tempDir: URL, clock: MutableTestClock) -> TaskStore {
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        return TaskStore(
            persistence: persistence,
            calendar: utcCalendar,
            nowProvider: { clock.now },
            startTimers: false
        )
    }

    // MARK: - AccentLight.antho & AppSettings

    @Test("AccentLight.antho round-trips JSON and returns Antho / أنثو in both themes")
    func anthoAccentRoundTripAndDisplayNames() throws {
        #expect(AccentLight.allCases == [.white, .iceBlue, .antho])

        #expect(AccentLight.antho.displayName(for: .dark, language: .english) == "Antho")
        #expect(AccentLight.antho.displayName(for: .light, language: .english) == "Antho")
        #expect(AccentLight.antho.displayName(for: .dark, language: .arabic) == "أنثو")
        #expect(AccentLight.antho.displayName(for: .light, language: .arabic) == "أنثو")

        // Existing labels remain exact
        #expect(AccentLight.white.displayName(for: .dark, language: .english) == "White Light")
        #expect(AccentLight.white.displayName(for: .light, language: .english) == "Dark Light")
        #expect(AccentLight.white.displayName(for: .dark, language: .arabic) == "إضاءة بيضاء")
        #expect(AccentLight.white.displayName(for: .light, language: .arabic) == "إضاءة داكنة")
        #expect(AccentLight.iceBlue.displayName(for: .dark, language: .english) == "Ice Blue")
        #expect(AccentLight.iceBlue.displayName(for: .dark, language: .arabic) == "أزرق جليدي")

        let encoded = try JSONEncoder().encode(AccentLight.antho)
        let decoded = try JSONDecoder().decode(AccentLight.self, from: encoded)
        #expect(decoded == .antho)
    }

    @Test("editorialSerifEnabled defaults to true and dismissedRolloverDayKey defaults to nil with legacy fallback")
    func editorialSerifAndRolloverKeyDefaultsAndPersistence() throws {
        let defaults = AppSettings()
        #expect(defaults.editorialSerifEnabled == true)
        #expect(defaults.dismissedRolloverDayKey == nil)

        // Legacy JSON missing both new fields
        let legacyJSON = Data(#"{"themeMode":"dark","accentLight":"antho"}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        #expect(decodedLegacy.accentLight == .antho)
        #expect(decodedLegacy.editorialSerifEnabled == true)
        #expect(decodedLegacy.dismissedRolloverDayKey == nil)

        // Round-trip explicit values
        let custom = AppSettings(
            accentLight: .antho,
            editorialSerifEnabled: false,
            dismissedRolloverDayKey: "2026-06-16"
        )
        let data = try JSONEncoder().encode(custom)
        let decodedCustom = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decodedCustom.accentLight == .antho)
        #expect(decodedCustom.editorialSerifEnabled == false)
        #expect(decodedCustom.dismissedRolloverDayKey == "2026-06-16")
    }

    // MARK: - Ambient Focus Session

    @Test("ActiveFocusSession lifecycle: start, tick, pause/resume, reset, complete at zero")
    func focusSessionLifecycle() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clock = MutableTestClock(makeDate(day: 15, hour: 10, minute: 0))
        let store = makeStore(tempDir: tempDir, clock: clock)
        let task = try #require(store.addTask(title: "Deep writing block"))

        #expect(store.activeFocusSession == nil)

        store.startFocus(taskId: task.id, durationMinutes: 25)
        let started = try #require(store.activeFocusSession)
        #expect(started.taskId == task.id)
        #expect(started.taskTitle == "Deep writing block")
        #expect(started.durationSeconds == 1500)
        #expect(started.remainingSeconds == 1500)
        #expect(started.isPaused == false)
        #expect(started.progress == 0.0)
        #expect(started.formattedRemaining == "25:00")

        // Tick 1s -> 24:59
        store.tickFocus(elapsedSeconds: 1.0)
        let afterOneSec = try #require(store.activeFocusSession)
        #expect(afterOneSec.remainingSeconds == 1499)
        #expect(afterOneSec.formattedRemaining == "24:59")
        #expect(abs(afterOneSec.progress - (1.0 / 1500.0)) < 0.0001)

        // Pause ignores ticks
        store.togglePauseFocus()
        #expect(store.activeFocusSession?.isPaused == true)
        store.tickFocus(elapsedSeconds: 60)
        #expect(store.activeFocusSession?.remainingSeconds == 1499)

        // Resume allows ticks again
        store.togglePauseFocus()
        #expect(store.activeFocusSession?.isPaused == false)
        store.tickFocus(elapsedSeconds: 299)
        #expect(store.activeFocusSession?.remainingSeconds == 1200)
        #expect(store.activeFocusSession?.formattedRemaining == "20:00")
        #expect(abs((store.activeFocusSession?.progress ?? 0) - 0.2) < 0.0001)

        // Title rename stays reflected
        store.updateTaskTitle(taskId: task.id, title: "Final draft sprint")
        #expect(store.activeFocusSession?.taskTitle == "Final draft sprint")

        // Reset restores full duration and pauses
        store.resetFocus()
        let reset = try #require(store.activeFocusSession)
        #expect(reset.remainingSeconds == 1500)
        #expect(reset.isPaused == true)
        #expect(reset.progress == 0.0)
        #expect(reset.formattedRemaining == "25:00")

        // Resume and drain to zero -> stops gracefully
        store.togglePauseFocus()
        store.tickFocus(elapsedSeconds: 1500)
        #expect(store.activeFocusSession == nil)
    }

    @Test("ActiveFocusSession stops automatically on task completion, deletion, progression completion, or expiration")
    func focusSessionAutoStopsOnTaskLifecycleChanges() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clock = MutableTestClock(makeDate(day: 15, hour: 14, minute: 0))
        let store = makeStore(tempDir: tempDir, clock: clock)

        let taskA = try #require(store.addTask(title: "Task A"))
        let taskB = try #require(store.addTask(title: "Task B"))
        let progTask = try #require(store.addTask(title: "Ship", isProgression: true, steps: ["One"]))

        // Auto-stop on completion
        store.startFocus(taskId: taskA.id)
        #expect(store.activeFocusSession?.taskId == taskA.id)
        store.toggleTaskCompletion(taskId: taskA.id)
        #expect(store.activeFocusSession == nil)

        // Auto-stop on deletion
        store.startFocus(taskId: taskB.id)
        #expect(store.activeFocusSession?.taskId == taskB.id)
        store.deleteTask(taskId: taskB.id)
        #expect(store.activeFocusSession == nil)

        // Auto-stop when final progression step completes parent
        store.startFocus(taskId: progTask.id)
        #expect(store.activeFocusSession?.taskId == progTask.id)
        store.toggleProgressionStep(taskId: progTask.id, stepId: progTask.steps[0].id)
        #expect(store.activeFocusSession == nil)

        // Auto-stop on midnight expiration sweep
        let expiring = try #require(store.addTask(title: "Before midnight", period: .thisDay))
        store.startFocus(taskId: expiring.id)
        clock.now = makeDate(day: 16, hour: 0, minute: 1)
        _ = store.performExpirationSweep()
        #expect(store.activeFocusSession == nil)

        // Starting focus for unknown task ID is a no-op
        store.startFocus(taskId: UUID())
        #expect(store.activeFocusSession == nil)
    }

    // MARK: - Morning Rollover Grace

    @Test("Morning rollover detects unfinished .thisDay tasks, ignores completed, carries over with fresh deadline, and dismisses for the day")
    func morningRolloverLifecycle() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let day1 = makeDate(day: 15, hour: 15, minute: 0)
        let clock = MutableTestClock(day1)
        let store = makeStore(tempDir: tempDir, clock: clock)

        let unfinished1 = try #require(store.addTask(title: "Unfinished alpha", period: .thisDay))
        let unfinished2 = try #require(store.addTask(title: "Unfinished beta", period: .thisDay))
        let completed = try #require(store.addTask(title: "Already done", period: .thisDay))
        store.toggleTaskCompletion(taskId: completed.id)
        let rolling24h = try #require(store.addTask(title: "Still active 24h", period: .twentyFourHours))

        // Roll past midnight into Day 2 morning
        clock.now = makeDate(day: 16, hour: 8, minute: 30)
        _ = store.performExpirationSweep()

        #expect(store.currentLocalDayKey == "2026-06-16")
        #expect(store.tasks.map(\.id) == [rolling24h.id])
        #expect(Set(store.yesterdayUnfinishedTasks.map(\.id)) == Set([unfinished1.id, unfinished2.id]))

        // Selective carry-over brings only unfinished1 back and leaves unfinished2 visible
        store.carryOverYesterdayTasks(taskIds: [unfinished1.id])
        #expect(store.tasks.contains { $0.id == unfinished1.id })
        #expect(store.yesterdayUnfinishedTasks.map(\.id) == [unfinished2.id])
        #expect(store.settings.dismissedRolloverDayKey == nil)

        let carried1 = try #require(store.tasks.first { $0.id == unfinished1.id })
        #expect(carried1.period == .thisDay)
        #expect(carried1.createdAt == clock.now)
        #expect(carried1.expirationDate(calendar: utcCalendar) == makeDate(day: 17, hour: 0, minute: 0))

        // Carry over remaining -> clears banner for the day
        store.carryOverYesterdayTasks()
        #expect(store.tasks.contains { $0.id == unfinished2.id })
        #expect(store.yesterdayUnfinishedTasks.isEmpty)
        #expect(store.settings.dismissedRolloverDayKey == "2026-06-16")

        // Verify persistence across reload
        let reloaded = makeStore(tempDir: tempDir, clock: clock)
        #expect(reloaded.settings.dismissedRolloverDayKey == "2026-06-16")
        #expect(reloaded.yesterdayUnfinishedTasks.isEmpty)
    }

    @Test("dismissRolloverBanner hides unfinished tasks for the current day only")
    func dismissRolloverBannerPersistsForCurrentDay() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clock = MutableTestClock(makeDate(day: 15, hour: 17, minute: 0))
        let store = makeStore(tempDir: tempDir, clock: clock)

        let task = try #require(store.addTask(title: "Carry candidate", period: .thisDay))

        // Day 2 rollover
        clock.now = makeDate(day: 16, hour: 9, minute: 0)
        _ = store.performExpirationSweep()
        #expect(store.yesterdayUnfinishedTasks.map(\.id) == [task.id])

        // Dismiss for Day 2
        store.dismissRolloverBanner()
        #expect(store.settings.dismissedRolloverDayKey == "2026-06-16")
        #expect(store.yesterdayUnfinishedTasks.isEmpty)

        // Reload on Day 2 still stays dismissed
        let reloaded = makeStore(tempDir: tempDir, clock: clock)
        #expect(reloaded.yesterdayUnfinishedTasks.isEmpty)

        // Advance past 36h window (Day 18) -> excluded even on a new day key
        clock.now = makeDate(day: 18, hour: 9, minute: 0)
        _ = reloaded.performExpirationSweep()
        #expect(reloaded.currentLocalDayKey == "2026-06-18")
        #expect(reloaded.yesterdayUnfinishedTasks.isEmpty)
    }
}
