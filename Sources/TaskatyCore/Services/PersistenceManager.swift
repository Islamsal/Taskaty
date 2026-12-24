import Foundation

/// Serializable root snapshot persisted to `state.json`.
public struct PersistedState: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var tasks: [TaskItem]
    public var archivedTasks: [TaskItem]
    public var settings: AppSettings
    public var titleHistory: [TaskTitleHistoryEntry]
    public var dailyRecords: [String: DailyCompletionRecord]
    public var recurringRecords: [String: RecurringTitleRecord]
    public var lastSavedAt: Date

    public init(
        schemaVersion: Int = PersistedState.currentSchemaVersion,
        tasks: [TaskItem] = [],
        archivedTasks: [TaskItem] = [],
        settings: AppSettings = AppSettings(),
        titleHistory: [TaskTitleHistoryEntry] = [],
        dailyRecords: [String: DailyCompletionRecord] = [:],
        recurringRecords: [String: RecurringTitleRecord] = [:],
        lastSavedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.tasks = tasks
        self.archivedTasks = archivedTasks
        self.settings = settings
        self.titleHistory = titleHistory
        self.dailyRecords = dailyRecords
        self.recurringRecords = recurringRecords
        self.lastSavedAt = lastSavedAt
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case tasks
        case archivedTasks
        case settings
        case titleHistory
        case dailyRecords
        case recurringRecords
        case lastSavedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion)
            ?? Self.currentSchemaVersion
        self.tasks = try container.decodeIfPresent([TaskItem].self, forKey: .tasks) ?? []
        self.archivedTasks = try container.decodeIfPresent([TaskItem].self, forKey: .archivedTasks) ?? []
        self.settings = try container.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        self.titleHistory = try container.decodeIfPresent([TaskTitleHistoryEntry].self, forKey: .titleHistory) ?? []
        self.dailyRecords = try container.decodeIfPresent([String: DailyCompletionRecord].self, forKey: .dailyRecords) ?? [:]
        self.recurringRecords = try container.decodeIfPresent([String: RecurringTitleRecord].self, forKey: .recurringRecords) ?? [:]
        self.lastSavedAt = try container.decodeIfPresent(Date.self, forKey: .lastSavedAt) ?? Date()
    }
}

/// Atomic JSON persistence manager storing state at `~/Library/Application Support/Taskaty/state.json`
/// (or a custom directory URL for deterministic unit testing).
public final class PersistenceManager: Sendable {
    public static let historyRetentionDays: Int = 7
    public static let stateFileName: String = "state.json"

    public let storageDirectoryURL: URL
    public let stateFileURL: URL

    public init(baseDirectoryURL: URL? = nil) {
        let directory: URL
        if let baseDirectoryURL {
            directory = baseDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            directory = appSupport.appendingPathComponent("Taskaty", isDirectory: true)
        }
        self.storageDirectoryURL = directory
        self.stateFileURL = directory.appendingPathComponent(Self.stateFileName, isDirectory: false)
    }

    /// Loads persisted state from disk.
    /// If `state.json` exists but is corrupted or unreadable JSON, preserves a timestamped backup
    /// (`state.corrupt.<timestamp>.json`) before falling back cleanly to a default `PersistedState()`.
    public func load() -> PersistedState {
        guard FileManager.default.fileExists(atPath: stateFileURL.path) else {
            return PersistedState()
        }
        do {
            let data = try Data(contentsOf: stateFileURL)
            let decoder = makeDecoder()
            return try decoder.decode(PersistedState.self, from: data)
        } catch {
            preserveCorruptedStateBackup()
            return PersistedState()
        }
    }

    /// Saves a forensic backup of an undecodable `state.json` so subsequent saves never silently erase user data.
    private func preserveCorruptedStateBackup() {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let suffix = String(UUID().uuidString.prefix(6)).lowercased()
        let backupURL = storageDirectoryURL.appendingPathComponent(
            "state.corrupt.\(stamp)-\(suffix).json",
            isDirectory: false
        )
        try? FileManager.default.copyItem(at: stateFileURL, to: backupURL)
    }

    /// Atomically persists the state snapshot to disk.
    public func save(_ state: PersistedState) throws {
        try FileManager.default.createDirectory(
            at: storageDirectoryURL,
            withIntermediateDirectories: true,
            attributes: nil
        )
        let encoder = makeEncoder()
        let data = try encoder.encode(state)
        try data.write(to: stateFileURL, options: [.atomic])
    }

    /// Prunes archived tasks older than `historyRetentionDays` relative to `referenceDate`.
    public func pruneOldArchivedTasks(
        _ archived: [TaskItem],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [TaskItem] {
        guard let cutoff = calendar.date(
            byAdding: .day,
            value: -Self.historyRetentionDays,
            to: referenceDate
        ) else {
            return archived
        }
        return archived.filter { item in
            let stamp = item.archivedAt ?? item.createdAt
            return stamp >= cutoff
        }
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}
