import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TaskatyCore

private final class HardeningTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: Date

    init(_ initial: Date) { self._now = initial }

    var now: Date {
        get { lock.lock(); defer { lock.unlock() }; return _now }
        set { lock.lock(); defer { lock.unlock() }; _now = newValue }
    }
}

@Suite("Core Security & Reliability Hardening (Audit #223)")
struct CoreSecurityHardeningTests {
    private let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func makeDate(year: Int = 2026, month: Int = 6, day: Int = 15, hour: Int, minute: Int = 0, second: Int = 0) -> Date {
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
            .appendingPathComponent("CoreHardeningTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func writePNG(to url: URL, width: Int, height: Int) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "CoreSecurityHardeningTests", code: 1)
        }
        context.setFillColor(CGColor(red: 0.85, green: 0.45, blue: 0.35, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = context.makeImage()!
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, cgImage, nil)
        CGImageDestinationFinalize(destination)
        return try Data(contentsOf: url)
    }

    // MARK: - C1: Lossy Enum & Per-Element State Decoding

    @Test("C1: Unknown enum values and single malformed elements do NOT wipe tasks or dashboard history")
    func lossyStateDecodingPreservesHealthyData() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let json = Data("""
        {
          "schemaVersion": 1,
          "settings": {
            "themeMode": "futureTheme",
            "accentLight": "emerald",
            "sidebarPosition": "floating",
            "language": "fr",
            "userICode": "BAD CODE\\u0000\\u202E",
            "appIcon": { "concept": "futureConcept", "theme": "futureTheme" },
            "islandPopupIntervalHours": 999,
            "preMidnightThresholdHours": 999
          },
          "tasks": [
            { "id": "not-a-uuid", "title": "Corrupt" },
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "title": "Healthy\\u202E Task\\nLine2",
              "isCompleted": false,
              "createdAt": 1750000000,
              "period": { "customHours": { "_0": 999999 } },
              "isProgression": false,
              "steps": [],
              "sortOrder": 0
            }
          ],
          "dailyRecords": {
            "2026-06-14": { "dateKey": "2026-06-14", "completedCount": 9, "totalCount": 4, "thisDayCompleted": 10 },
            "bad": "not-an-object"
          }
        }
        """.utf8)
        try json.write(to: persistence.stateFileURL)

        let loaded = persistence.load()
        // Settings fall back safely without throwing
        #expect(loaded.settings.themeMode == .dark)
        #expect(loaded.settings.accentLight == .white)
        #expect(loaded.settings.sidebarPosition == .left)
        #expect(loaded.settings.language == .english)
        #expect(loaded.settings.appIcon == AppIconConfig())
        #expect(TaskTextSanitizer.isValidICode(loaded.settings.userICode))
        #expect(loaded.settings.islandPopupIntervalHours == 24.0)
        #expect(loaded.settings.preMidnightThresholdHours == 12.0)

        // Healthy task survived & sanitized + TaskPeriod normalized
        #expect(loaded.tasks.count == 1)
        #expect(loaded.tasks[0].title == "Healthy Task Line2")
        #expect(loaded.tasks[0].period == .customHours(168))

        // Corrupt dailyRecord skipped; valid one clamped (completed <= total)
        #expect(loaded.dailyRecords.count == 1)
        let rec = try #require(loaded.dailyRecords["2026-06-14"])
        #expect(rec.totalCount == 4)
        #expect(rec.completedCount == 4)
        #expect(rec.thisDayCompleted == 4)
    }

    // MARK: - C2 & H4: Avatar Security & Owner-Only POSIX Permissions

    @Test("C2: AvatarStorageManager rejects symlinks, path traversal, PDFs, dangerous extensions, and sets 0700/0600")
    func avatarStorageSecurityAndPermissions() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let manager = AvatarStorageManager(baseDirectoryURL: tempDir)
        let validPNG = tempDir.appendingPathComponent("ok.png")
        _ = try writePNG(to: validPNG, width: 32, height: 32)

        // Symlink input rejected
        let symlinkInput = tempDir.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: symlinkInput, withDestinationURL: validPNG)
        #expect(throws: AvatarStorageError.unreadableImage) {
            try manager.saveOriginalImage(from: symlinkInput)
        }

        // Dangerous extension neutralized to raster preferred extension (.png)
        let htmlPolyglot = tempDir.appendingPathComponent("avatar.html")
        try Data(contentsOf: validPNG).write(to: htmlPolyglot)
        let savedSafe = try manager.saveOriginalImage(from: htmlPolyglot)
        #expect(savedSafe.filename.hasSuffix(".png"))

        // POSIX permissions: 0700 dir, 0600 file
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: manager.avatarsDirectoryURL.path)
        let dirPerm = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(dirPerm == 0o700)

        let savedURL = try #require(manager.avatarURL(for: ProfileAvatarConfig(filename: savedSafe.filename)))
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: savedURL.path)
        let filePerm = (fileAttrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(filePerm == 0o600)

        // Symlink placed inside Avatars/ rejected by avatarURL(for:)
        let evilLinkName = "profile_avatar_evil.png"
        let evilLinkURL = manager.avatarsDirectoryURL.appendingPathComponent(evilLinkName)
        try FileManager.default.createSymbolicLink(at: evilLinkURL, withDestinationURL: validPNG)
        #expect(manager.avatarURL(for: ProfileAvatarConfig(filename: evilLinkName)) == nil)

        // Path traversal / non-prefixed filename rejected
        #expect(manager.avatarURL(for: ProfileAvatarConfig(filename: "../../etc/passwd")) == nil)
        #expect(manager.avatarURL(for: ProfileAvatarConfig(filename: "not_prefixed.png")) == nil)
        #expect(manager.avatarURL(for: ProfileAvatarConfig(filename: "profile_avatar_bad\0.png")) == nil)

        // Minimal PDF rejected
        let pdfURL = tempDir.appendingPathComponent("doc.pdf")
        try Data("%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF".utf8).write(to: pdfURL)
        #expect(throws: AvatarStorageError.unreadableImage) {
            try manager.saveOriginalImage(from: pdfURL)
        }
    }

    @Test("H4: PersistenceManager writes 0700 directory and 0600 state.json")
    func persistenceManagerOwnerOnlyPermissions() throws {
        let tempDir = makeTempDir().appendingPathComponent("secure_store", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir.deletingLastPathComponent()) }

        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        try persistence.save(PersistedState())

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: tempDir.path)
        #expect((dirAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)

        let fileAttrs = try FileManager.default.attributesOfItem(atPath: persistence.stateFileURL.path)
        #expect((fileAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    // MARK: - H1: ActiveFocusSession Wall-Clock, NaN, Int.max, Sleep/Wake

    @Test("H1: ActiveFocusSession resists NaN/Infinity, Int.max durationMinutes, and syncs wall-clock across sleep")
    @MainActor
    func focusSessionWallClockAndSafetyGuards() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // NaN / Infinity safety (must not crash!)
        let nanSession = ActiveFocusSession(taskId: UUID(), taskTitle: "NaN", durationSeconds: .nan, remainingSeconds: .infinity)
        #expect(nanSession.durationSeconds == 1500)
        #expect(nanSession.remainingSeconds.isFinite)
        #expect(nanSession.formattedRemaining == "25:00")
        #expect(nanSession.progress.isFinite)

        let clock = HardeningTestClock(makeDate(day: 15, hour: 10, minute: 0))
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, calendar: utcCalendar, nowProvider: { clock.now }, startTimers: false)

        let task = try #require(store.addTask(title: "Focus safety"))
        // Int.max clamped safely to 480 minutes (no integer overflow!)
        store.startFocus(taskId: task.id, durationMinutes: Int.max)
        #expect(store.activeFocusSession?.durationSeconds == 480.0 * 60.0)

        // Wall-clock sleep/wake check: simulate 20m passing while paused vs running
        store.startFocus(taskId: task.id, durationMinutes: 25)
        clock.now = makeDate(day: 15, hour: 10, minute: 20)
        store.togglePauseFocus() // pauses & reconciles against wall clock!
        #expect(store.activeFocusSession?.isPaused == true)
        #expect(store.activeFocusSession?.targetEndDate == nil)
        #expect(store.activeFocusSession?.remainingSeconds == 5.0 * 60.0)
        #expect(store.activeFocusSession?.formattedRemaining == "05:00")

        // Resume & advance past end -> stops cleanly on pause reconciliation
        store.togglePauseFocus()
        clock.now = makeDate(day: 15, hour: 10, minute: 30)
        store.togglePauseFocus()
        #expect(store.activeFocusSession == nil)

        // M8: Completed task cannot start focus
        store.toggleTaskCompletion(taskId: task.id)
        store.startFocus(taskId: task.id, durationMinutes: 25)
        #expect(store.activeFocusSession == nil)
    }

    // MARK: - H2: Morning Rollover No Resurrection & No Stale Months-Old Tasks

    @Test("H2: Morning rollover excludes Day 3 resurrection and stale 10-day-old tasks")
    @MainActor
    func morningRolloverExcludesResurrectionAndStaleTasks() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let day1 = makeDate(day: 15, hour: 12, minute: 0)
        let clock = HardeningTestClock(day1)
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, calendar: utcCalendar, nowProvider: { clock.now }, startTimers: false)

        let day1Task = try #require(store.addTask(title: "Day 1 task", period: .thisDay))

        // Day 2 morning -> Day 1 task surfaces in rollover
        clock.now = makeDate(day: 16, hour: 9, minute: 0)
        _ = store.performExpirationSweep()
        #expect(store.yesterdayUnfinishedTasks.map(\.id) == [day1Task.id])

        // Dismiss on Day 2
        store.dismissRolloverBanner()
        #expect(store.yesterdayUnfinishedTasks.isEmpty)

        // Day 3 morning -> Day 1 task MUST NOT resurrect!
        clock.now = makeDate(day: 17, hour: 9, minute: 0)
        _ = store.performExpirationSweep()
        #expect(store.yesterdayUnfinishedTasks.isEmpty)

        // Stale 10-day-old task swept after app reopen MUST NOT appear as yesterday
        let staleTask = TaskItem(
            title: "10-day-old task",
            isCompleted: false,
            createdAt: makeDate(day: 7, hour: 10, minute: 0),
            period: .thisDay
        )
        let stalePersistence = PersistenceManager(baseDirectoryURL: makeTempDir())
        defer { try? FileManager.default.removeItem(at: stalePersistence.storageDirectoryURL) }
        try stalePersistence.save(PersistedState(tasks: [staleTask]))
        let reopened = TaskStore(persistence: stalePersistence, calendar: utcCalendar, nowProvider: { clock.now }, startTimers: false)
        #expect(reopened.tasks.isEmpty)
        #expect(reopened.yesterdayUnfinishedTasks.isEmpty)
    }

    // MARK: - H5: Non-Finite Double Formatting Safety

    @Test("H5: Non-finite and huge Double values never crash AppSettings or TaskPeriod formatters")
    func nonFiniteDoubleFormattingSafety() {
        #expect(AppSettings.sanitizePopupInterval(.nan) == 1.0)
        #expect(AppSettings.sanitizePopupInterval(.infinity) == 1.0)
        #expect(AppSettings.sanitizePopupInterval(1e20) == 24.0)
        #expect(AppSettings.label(forPopupIntervalHours: 1e20) == "Every 24 hours")
        #expect(AppSettings.label(forPopupIntervalHours: .nan) == "Every 1 hour")

        #expect(TaskPeriod.formatDuration(.infinity) == "∞")
        #expect(TaskPeriod.formatDuration(.nan) == "< 1m")
        #expect(!TaskPeriod.formatDuration(1e20).isEmpty)
        #expect(!DayProgressCalculator.isWithinPreMidnightWindow(date: Date(), thresholdHours: .nan))
    }

    // MARK: - H6 & M3: Non-Gregorian Calendar & Invalid/Future Date Keys

    @Test("H6 & M3: dateKey stays Gregorian under Buddhist/Hijri calendars and rejects invalid/future keys")
    func gregorianKeysAndInvalidDateRejection() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(secondsFromGMT: 0)!
        let june15 = makeDate(year: 2026, month: 6, day: 15, hour: 12)
        #expect(DashboardMetricsCalculator.dateKey(for: june15, calendar: buddhist) == "2026-06-15")

        // Invalid overflowing date keys rejected
        #expect(DashboardMetricsCalculator.date(fromKey: "2026-02-30", calendar: utcCalendar) == nil)
        #expect(DashboardMetricsCalculator.date(fromKey: "2026-99-99", calendar: utcCalendar) == nil)
        #expect(DashboardMetricsCalculator.date(fromKey: "2026-6-5", calendar: utcCalendar) == nil)

        var daily: [String: DailyCompletionRecord] = [
            "2026-06-15": DailyCompletionRecord(dateKey: "2026-06-15", completedCount: 2, totalCount: 3),
            "2026-02-30": DailyCompletionRecord(dateKey: "2026-02-30", completedCount: 5, totalCount: 5),
            "2099-01-01": DailyCompletionRecord(dateKey: "2099-01-01", completedCount: 9, totalCount: 9)
        ]
        var recurring: [String: RecurringTitleRecord] = [:]
        DashboardMetricsCalculator.pruneRecords(
            dailyRecords: &daily,
            recurringRecords: &recurring,
            referenceDate: june15,
            calendar: utcCalendar
        )
        #expect(Array(daily.keys) == ["2026-06-15"])
    }

    // MARK: - M4, M6, R1, R4

    @Test("M4 & M6: Completing prompted task clears pre-midnight prompt; carryOver preserves completed progression steps")
    @MainActor
    func promptClearAndProgressionCarryOver() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clock = HardeningTestClock(makeDate(day: 15, hour: 22, minute: 0))
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, calendar: utcCalendar, nowProvider: { clock.now }, startTimers: false)

        let task = try #require(store.addTask(title: "Late task", period: .thisDay))
        #expect(store.activePreMidnightPrompt?.taskId == task.id)
        store.toggleTaskCompletion(taskId: task.id)
        #expect(store.activePreMidnightPrompt == nil)

        // Carry over unfinished progression task preserves completed step state
        let prog = try #require(store.addTask(title: "Multi-step", period: .thisDay, isProgression: true, steps: ["Step 1", "Step 2"]))
        store.toggleProgressionStep(taskId: prog.id, stepId: prog.steps[0].id)
        clock.now = makeDate(day: 16, hour: 9, minute: 0)
        _ = store.performExpirationSweep()
        store.carryOverYesterdayTasks()
        let carried = try #require(store.tasks.first { $0.id == prog.id })
        #expect(carried.steps[0].isCompleted == true)
        #expect(carried.steps[1].isCompleted == false)
    }

    @Test("R1: Midnight-DST spring-forward timezone (America/Havana) returns true 00:00 next day")
    func midnightDSTSpringForward() throws {
        var havana = Calendar(identifier: .gregorian)
        havana.timeZone = try #require(TimeZone(identifier: "America/Havana"))
        // March 8, 2026 skips 00:00 -> startOfDay is 01:00; next midnight (March 9) MUST be 00:00!
        let comps = DateComponents(calendar: havana, timeZone: havana.timeZone, year: 2026, month: 3, day: 8, hour: 12)
        let march8Noon = try #require(havana.date(from: comps))
        let nextMid = DayProgressCalculator.nextMidnight(after: march8Noon, calendar: havana)
        let nextComps = havana.dateComponents([.year, .month, .day, .hour, .minute, .second], from: nextMid)
        #expect(nextComps.year == 2026)
        #expect(nextComps.month == 3)
        #expect(nextComps.day == 9)
        #expect(nextComps.hour == 0)
        #expect(nextComps.minute == 0)
        #expect(nextComps.second == 0)
    }

    @Test("R4: TaskPredictionEngine ignores future-timestamp bonus boost")
    func predictionEngineFutureTimestampGuard() {
        let now = makeDate(day: 15, hour: 12)
        let history = [
            TaskTitleHistoryEntry(normalizedKey: "ship alpha", title: "Ship alpha", useCount: 1, firstUsedAt: now, lastUsedAt: now),
            TaskTitleHistoryEntry(normalizedKey: "ship beta", title: "Ship beta", useCount: 1, firstUsedAt: now, lastUsedAt: now.addingTimeInterval(86_400 * 30))
        ]
        // "Ship alpha" gets +3 recency bonus; future "Ship beta" gets 0 bonus
        let pred = TaskPredictionEngine.predict(for: "Ship", history: history, now: now)
        #expect(pred?.canonicalTitle == "Ship alpha")
    }
}
