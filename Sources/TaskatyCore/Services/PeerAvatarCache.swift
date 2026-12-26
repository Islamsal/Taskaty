import Foundation

/// Cached verified plaintext peer avatar thumbnail paired with its D1 `ETag` and SHA-256 hash.
public struct CachedPeerAvatar: Equatable, Sendable {
    public let peerId: String
    public let avatarHash: String
    public let etag: String
    public let data: Data
    public let cachedAt: Date

    public init(peerId: String, avatarHash: String, etag: String, data: Data, cachedAt: Date) {
        self.peerId = peerId
        self.avatarHash = avatarHash
        self.etag = etag
        self.data = data
        self.cachedAt = cachedAt
    }
}

/// Secure persistent disk cache under `<baseDirectoryURL>/PeerAvatars/` (`0700` dir, `0600` files).
/// Enforces atomic `O_NOFOLLOW` writes, strict path-traversal sanitization, and a bounded 64-entry LRU.
public final class PeerAvatarCache: @unchecked Sendable {
    public static let folderName: String = "PeerAvatars"
    public static let indexFileName: String = "index.json"
    public static let maxEntries: Int = 64

    private struct IndexEntry: Codable, Equatable, Sendable {
        var peerId: String
        var avatarHash: String
        var etag: String
        var filename: String
        var cachedAt: Date
        var lastAccessedAt: Date
    }

    public let cacheDirectoryURL: URL
    private let indexFileURL: URL
    private let lock = NSLock()

    public init(baseDirectoryURL: URL? = nil) {
        let base: URL
        if let baseDirectoryURL {
            base = baseDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            base = appSupport.appendingPathComponent("Taskaty", isDirectory: true)
        }
        self.cacheDirectoryURL = base.appendingPathComponent(Self.folderName, isDirectory: true)
        self.indexFileURL = self.cacheDirectoryURL.appendingPathComponent(Self.indexFileName, isDirectory: false)
    }

    /// Returns the cached verified avatar bytes + metadata for `peerId`, or `nil` if absent/invalid.
    public func cachedEntry(forPeerId peerId: String) -> CachedPeerAvatar? {
        lock.lock()
        defer { lock.unlock() }

        guard let safePeer = Self.sanitizeIdentifier(peerId) else { return nil }
        var index = loadIndex()
        guard let entry = index[safePeer],
              Self.isSafeFilename(entry.filename) else {
            return nil
        }

        let fileURL = cacheDirectoryURL.appendingPathComponent(entry.filename, isDirectory: false)
        guard let data = readSecureRegularFile(at: fileURL),
              !data.isEmpty,
              data.count <= PeerAvatarCodec.maxPlaintextBytes,
              PeerAvatarCodec.sha256Hex(data) == entry.avatarHash.lowercased() else {
            index.removeValue(forKey: safePeer)
            saveIndex(index)
            return nil
        }

        var updated = entry
        updated.lastAccessedAt = Date()
        index[safePeer] = updated
        saveIndex(index)

        return CachedPeerAvatar(
            peerId: safePeer,
            avatarHash: entry.avatarHash.lowercased(),
            etag: entry.etag,
            data: data,
            cachedAt: entry.cachedAt
        )
    }

    /// Stores verified plaintext avatar bytes atomically (`0600`, `O_NOFOLLOW`), updating LRU index.
    public func store(data: Data, etag: String, avatarHash: String, forPeerId peerId: String) throws {
        lock.lock()
        defer { lock.unlock() }

        guard let safePeer = Self.sanitizeIdentifier(peerId),
              let safeHash = Self.sanitizeHexHash(avatarHash) else {
            throw PeerAvatarCodecError.unreadableSource
        }
        guard !data.isEmpty, data.count <= PeerAvatarCodec.maxPlaintextBytes else {
            throw PeerAvatarCodecError.exceedsByteLimit(actual: data.count, limit: PeerAvatarCodec.maxPlaintextBytes)
        }
        guard PeerAvatarCodec.sha256Hex(data) == safeHash else {
            throw PeerAvatarCodecError.hashMismatch
        }

        try PersistenceManager.ensureSecureDirectory(at: cacheDirectoryURL)
        var index = loadIndex()

        let filename = "\(safePeer)_\(safeHash.prefix(16)).img"
        let destinationURL = cacheDirectoryURL.appendingPathComponent(filename, isDirectory: false)

        // Remove any superseded file for this peer if filename changed
        if let existing = index[safePeer], existing.filename != filename, Self.isSafeFilename(existing.filename) {
            removeSafeFile(named: existing.filename)
        }

        try PersistenceManager.writeAtomicallySecure(data: data, to: destinationURL)

        let now = Date()
        let cleanedETag = etag.trimmingCharacters(in: CharacterSet(charactersIn: "\" \t\r\n"))
        index[safePeer] = IndexEntry(
            peerId: safePeer,
            avatarHash: safeHash,
            etag: cleanedETag.isEmpty ? safeHash : cleanedETag,
            filename: filename,
            cachedAt: now,
            lastAccessedAt: now
        )

        // Enforce bounded LRU cap (64 entries)
        if index.count > Self.maxEntries {
            let sorted = index.values.sorted { $0.lastAccessedAt > $1.lastAccessedAt }
            let toEvict = sorted.dropFirst(Self.maxEntries)
            for stale in toEvict {
                removeSafeFile(named: stale.filename)
                index.removeValue(forKey: stale.peerId)
            }
        }

        saveIndex(index)
    }

    /// Removes the cached entry and backing file for `peerId`.
    public func remove(forPeerId peerId: String) {
        lock.lock()
        defer { lock.unlock() }

        guard let safePeer = Self.sanitizeIdentifier(peerId) else { return }
        var index = loadIndex()
        guard let existing = index.removeValue(forKey: safePeer) else { return }
        if Self.isSafeFilename(existing.filename) {
            removeSafeFile(named: existing.filename)
        }
        saveIndex(index)
    }

    /// Clears all cached peer avatar files and resets `index.json`.
    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }

        let index = loadIndex()
        for entry in index.values where Self.isSafeFilename(entry.filename) {
            removeSafeFile(named: entry.filename)
        }
        if FileManager.default.fileExists(atPath: indexFileURL.path) {
            try? FileManager.default.removeItem(at: indexFileURL)
        }
    }

    // MARK: - Private Helpers

    private func loadIndex() -> [String: IndexEntry] {
        guard let data = readSecureRegularFile(at: indexFileURL) else {
            return [:]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode([String: IndexEntry].self, from: data)) ?? [:]
    }

    private func saveIndex(_ index: [String: IndexEntry]) {
        guard (try? PersistenceManager.ensureSecureDirectory(at: cacheDirectoryURL)) != nil else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(index) else { return }
        try? PersistenceManager.writeAtomicallySecure(data: data, to: indexFileURL)
    }

    private func readSecureRegularFile(at url: URL) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isSymbolicLink == false,
              values.isRegularFile == true,
              (values.fileSize ?? 0) <= PeerAvatarCodec.maxPlaintextBytes + 65_536 else {
            return nil
        }
        let resolvedDir = cacheDirectoryURL.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedFile = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolvedFile.hasPrefix(resolvedDir + "/") else {
            return nil
        }
        return try? Data(contentsOf: url)
    }

    private func removeSafeFile(named filename: String) {
        guard Self.isSafeFilename(filename) else { return }
        let target = cacheDirectoryURL.appendingPathComponent(filename, isDirectory: false)
        guard let values = try? target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isSymbolicLink == false,
              values.isRegularFile == true else {
            return
        }
        let resolvedDir = cacheDirectoryURL.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedFile = target.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolvedFile.hasPrefix(resolvedDir + "/") else { return }
        try? FileManager.default.removeItem(at: target)
    }

    static func sanitizeIdentifier(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return trimmed.lowercased()
    }

    static func sanitizeHexHash(_ raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\" \t\r\n")).lowercased()
        guard lower.count == 64 else { return nil }
        let hexChars = CharacterSet(charactersIn: "0123456789abcdef")
        guard lower.unicodeScalars.allSatisfy({ hexChars.contains($0) }) else { return nil }
        return lower
    }

    private static func isSafeFilename(_ filename: String) -> Bool {
        guard !filename.isEmpty,
              !filename.hasPrefix("."),
              !filename.contains("/"),
              !filename.contains("\\"),
              !filename.contains(".."),
              filename.hasSuffix(".img"),
              !filename.unicodeScalars.contains(where: { $0.value <= 0x1F || $0.value == 0x7F }) else {
            return false
        }
        return true
    }
}
