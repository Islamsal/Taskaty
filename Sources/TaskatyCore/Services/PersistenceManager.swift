import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Internal sink used to advance a JSON unkeyed container past a single malformed element
/// without discarding the rest of the array.
private struct AnyJSONValue: Decodable {
    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int?
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { self.stringValue = "\(intValue)"; self.intValue = intValue }
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if single.decodeNil() { return }
            if (try? single.decode(Bool.self)) != nil { return }
            if (try? single.decode(Double.self)) != nil { return }
            if (try? single.decode(String.self)) != nil { return }
        }
        if var array = try? decoder.unkeyedContainer() {
            while !array.isAtEnd {
                _ = try? array.decode(AnyJSONValue.self)
            }
            return
        }
        if let object = try? decoder.container(keyedBy: DynamicKey.self) {
            for key in object.allKeys {
                _ = try? object.decode(AnyJSONValue.self, forKey: key)
            }
        }
    }
}

func decodeLossyArray<T: Decodable, K: CodingKey>(
    from container: KeyedDecodingContainer<K>,
    forKey key: K
) -> [T] {
    guard container.contains(key),
          var array = try? container.nestedUnkeyedContainer(forKey: key) else {
        return []
    }
    var results: [T] = []
    while !array.isAtEnd {
        if let element = try? array.decode(T.self) {
            results.append(element)
        } else {
            _ = try? array.decode(AnyJSONValue.self)
        }
    }
    return results
}

private struct DynamicStringKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

private func decodeLossyDictionary<V: Decodable, K: CodingKey>(
    from container: KeyedDecodingContainer<K>,
    forKey key: K
) -> [String: V] {
    guard container.contains(key),
          let nested = try? container.nestedContainer(keyedBy: DynamicStringKey.self, forKey: key) else {
        return [:]
    }
    var result: [String: V] = [:]
    for entryKey in nested.allKeys {
        if let value = try? nested.decode(V.self, forKey: entryKey) {
            result[entryKey.stringValue] = value
        }
    }
    return result
}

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
    public var socialState: SocialCircleState
    public var lastSavedAt: Date

    public init(
        schemaVersion: Int = PersistedState.currentSchemaVersion,
        tasks: [TaskItem] = [],
        archivedTasks: [TaskItem] = [],
        settings: AppSettings = AppSettings(),
        titleHistory: [TaskTitleHistoryEntry] = [],
        dailyRecords: [String: DailyCompletionRecord] = [:],
        recurringRecords: [String: RecurringTitleRecord] = [:],
        socialState: SocialCircleState = SocialCircleState(),
        lastSavedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.tasks = tasks
        self.archivedTasks = archivedTasks
        self.settings = settings
        self.titleHistory = titleHistory
        self.dailyRecords = dailyRecords
        self.recurringRecords = recurringRecords
        self.socialState = socialState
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
        case socialState
        case lastSavedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = (try? container.decodeIfPresent(Int.self, forKey: .schemaVersion))
            ?? Self.currentSchemaVersion
        self.tasks = decodeLossyArray(from: container, forKey: .tasks)
        self.archivedTasks = decodeLossyArray(from: container, forKey: .archivedTasks)
        self.settings = (try? container.decodeIfPresent(AppSettings.self, forKey: .settings)) ?? AppSettings()
        self.titleHistory = decodeLossyArray(from: container, forKey: .titleHistory)
        self.dailyRecords = decodeLossyDictionary(from: container, forKey: .dailyRecords)
        self.recurringRecords = decodeLossyDictionary(from: container, forKey: .recurringRecords)
        self.socialState = (try? container.decodeIfPresent(SocialCircleState.self, forKey: .socialState)) ?? SocialCircleState()
        self.lastSavedAt = (try? container.decodeIfPresent(Date.self, forKey: .lastSavedAt)) ?? Date()
    }
}

/// Atomic JSON persistence manager storing state at `~/Library/Application Support/Taskaty/state.json`
/// (or a custom directory URL for deterministic unit testing) with owner-only POSIX permissions (`0700`/`0600`).
public final class PersistenceManager: Sendable {
    public static let historyRetentionDays: Int = 7
    public static let stateFileName: String = "state.json"
    public static let maxStateFileSizeBytes: Int = 50 * 1024 * 1024
    public static let maxCorruptBackups: Int = 5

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
    /// Rejects non-regular files/symlinks or oversized files, and preserves a bounded forensic backup
    /// (`state.corrupt.<timestamp>.json`, `0600`) when JSON is undecodable.
    public func load() -> PersistedState {
        let fm = FileManager.default
        guard fm.fileExists(atPath: stateFileURL.path) else {
            return PersistedState()
        }
        do {
            let values = try stateFileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isSymbolicLink != true,
                  values.isRegularFile == true,
                  (values.fileSize ?? 0) <= Self.maxStateFileSizeBytes else {
                preserveCorruptedStateBackup()
                return PersistedState()
            }
            let data = try Data(contentsOf: stateFileURL)
            let decoder = makeDecoder()
            return try decoder.decode(PersistedState.self, from: data)
        } catch {
            preserveCorruptedStateBackup()
            return PersistedState()
        }
    }

    /// Saves a forensic backup of an undecodable `state.json` (with `0600` permissions),
    /// retaining at most `maxCorruptBackups` files.
    private func preserveCorruptedStateBackup() {
        let fm = FileManager.default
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
        do {
            let values = try stateFileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            if values.isSymbolicLink != true,
               values.isRegularFile == true,
               (values.fileSize ?? 0) <= Self.maxStateFileSizeBytes {
                let raw = try Data(contentsOf: stateFileURL)
                try Self.writeAtomicallySecure(data: raw, to: backupURL)
            }
        } catch {
            // Best-effort forensic backup
        }
        pruneOldCorruptBackups()
        _ = fm
    }

    private func pruneOldCorruptBackups() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: storageDirectoryURL,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let corruptFiles = entries.filter {
            $0.lastPathComponent.hasPrefix("state.corrupt.") && $0.lastPathComponent.hasSuffix(".json")
        }
        guard corruptFiles.count > Self.maxCorruptBackups else { return }
        let sorted = corruptFiles.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }
        for stale in sorted.dropFirst(Self.maxCorruptBackups) {
            try? fm.removeItem(at: stale)
        }
    }

    /// Atomically persists the state snapshot to disk with owner-only permissions (`0700` dir, `0600` file).
    public func save(_ state: PersistedState) throws {
        try Self.ensureSecureDirectory(at: storageDirectoryURL)
        let encoder = makeEncoder()
        let data = try encoder.encode(state)
        try Self.writeAtomicallySecure(data: data, to: stateFileURL)
    }

    /// Ensures `directoryURL` exists and has owner-only POSIX permissions (`0700`).
    public static func ensureSecureDirectory(at directoryURL: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try fm.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
    }

    /// Writes `data` atomically to `destinationURL` by creating a sibling temp file with `0600`
    /// permissions (`O_CREAT | O_EXCL | O_NOFOLLOW`) and renaming it over the target.
    public static func writeAtomicallySecure(data: Data, to destinationURL: URL) throws {
        let dirURL = destinationURL.deletingLastPathComponent()
        let tempURL = dirURL.appendingPathComponent(
            ".\(destinationURL.lastPathComponent).\(UUID().uuidString).tmp",
            isDirectory: false
        )

        #if canImport(Darwin)
        let fd = open(tempURL.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        var closed = false
        defer {
            if !closed { close(fd) }
        }
        do {
            try data.withUnsafeBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress, rawBuffer.count > 0 else { return }
                var remaining = rawBuffer.count
                var offset = 0
                while remaining > 0 {
                    let written = Darwin.write(fd, baseAddress.advanced(by: offset), remaining)
                    if written < 0 {
                        if errno == EINTR { continue }
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                    offset += written
                    remaining -= written
                }
            }
            _ = fsync(fd)
            close(fd)
            closed = true
            if rename(tempURL.path, destinationURL.path) != 0 {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
        #else
        try data.write(to: tempURL, options: [])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
        _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: tempURL)
        #endif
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
