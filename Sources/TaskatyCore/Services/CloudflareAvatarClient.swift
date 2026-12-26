import CryptoKit
import Foundation

/// Transport abstraction so production uses `URLSession` and unit tests inject a deterministic mock.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

/// Default `URLSession`-backed transport for `CloudflareAvatarClient`.
public struct URLSessionHTTPTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }
}

/// Errors thrown by `CloudflareAvatarClient`.
public enum CloudflareAvatarClientError: Error, Equatable, Sendable {
    case insecureBaseURL
    case invalidEndpointURL
    case invalidIdentifier
    case unauthorized
    case forbidden
    case payloadTooLarge
    case unexpectedStatus(Int)
    case invalidResponse
    case codecError(PeerAvatarCodecError)
}

/// Server receipt returned after uploading an encrypted avatar BLOB to D1 `profile_avatars`.
public struct AvatarUploadReceipt: Equatable, Sendable {
    public let avatarHash: String
    public let etag: String
    public let byteSize: Int
    public let updatedAt: Int

    public init(avatarHash: String, etag: String, byteSize: Int, updatedAt: Int) {
        self.avatarHash = avatarHash
        self.etag = etag
        self.byteSize = byteSize
        self.updatedAt = updatedAt
    }
}

/// Result of a conditional `GET /profile/avatar/:userId` request.
public enum PeerAvatarFetchResult: Sendable {
    case notModified(etag: String)
    case updated(DecodedPeerAvatar, rawData: Data, etag: String)
    case notFound
}

/// Strict-concurrency, zero-AppKit client for the Cloudflare Workers + D1 `profile_avatars` endpoints.
/// Enforces HTTPS (allowing `127.0.0.1` / `localhost` for local testing only), Ed25519 request signing,
/// canonical `X-Avatar-Sig` metadata signatures, `If-None-Match` (`304 Not Modified`), and AES-GCM E2EE.
public struct CloudflareAvatarClient: Sendable {
    private let transport: HTTPTransport
    private let nowProvider: @Sendable () -> Date

    public init(
        transport: HTTPTransport = URLSessionHTTPTransport(),
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.transport = transport
        self.nowProvider = nowProvider
    }

    // MARK: - Endpoints

    /// Encrypts `encoded` via `PeerAvatarCodec.encrypt`, signs request + avatar metadata with Ed25519,
    /// and uploads raw ciphertext bytes via `PUT /profile/avatar`.
    public func uploadProfileAvatar(
        hubBaseURL: URL,
        userId: String,
        encoded: EncodedPeerAvatar,
        signingKey: Curve25519.Signing.PrivateKey,
        existingAvatarKey: Data? = nil
    ) async throws -> (receipt: AvatarUploadReceipt, encrypted: EncryptedPeerAvatar) {
        let validatedBase = try Self.validatedBaseURL(hubBaseURL)
        guard let safeUserId = PeerAvatarCache.sanitizeIdentifier(userId) else {
            throw CloudflareAvatarClientError.invalidIdentifier
        }

        let encrypted: EncryptedPeerAvatar
        do {
            encrypted = try PeerAvatarCodec.encrypt(
                encoded,
                ownerUserId: safeUserId,
                existingKeyData: existingAvatarKey
            )
        } catch let error as PeerAvatarCodecError {
            throw CloudflareAvatarClientError.codecError(error)
        }

        let path = "/profile/avatar"
        guard let url = Self.endpointURL(base: validatedBase, path: path) else {
            throw CloudflareAvatarClientError.invalidEndpointURL
        }

        let timestamp = Int(nowProvider().timeIntervalSince1970)
        let nonce = UUID().uuidString.lowercased()
        let requestSig = try Self.signRequest(
            method: "PUT",
            path: path,
            timestamp: timestamp,
            nonce: nonce,
            body: encrypted.ciphertextBlob,
            with: signingKey
        )
        let avatarMetaMessage = "taskaty-avatar-meta-v1\n\(safeUserId)\n\(encrypted.avatarHash)\n\(encrypted.byteSize)"
        let avatarSig = try signingKey.signature(for: Data(avatarMetaMessage.utf8)).base64EncodedString()

        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.httpBody = encrypted.ciphertextBlob
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(safeUserId, forHTTPHeaderField: "X-Taskaty-User")
        request.setValue(String(timestamp), forHTTPHeaderField: "X-Taskaty-Timestamp")
        request.setValue(nonce, forHTTPHeaderField: "X-Taskaty-Nonce")
        request.setValue(requestSig, forHTTPHeaderField: "X-Taskaty-Signature")
        request.setValue(encrypted.avatarHash, forHTTPHeaderField: "X-Avatar-Hash")
        request.setValue(encrypted.mimeType, forHTTPHeaderField: "X-Avatar-Mime")
        request.setValue(avatarSig, forHTTPHeaderField: "X-Avatar-Sig")

        let (responseData, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudflareAvatarClientError.invalidResponse
        }

        try Self.checkErrorStatus(http.statusCode)
        guard (200...299).contains(http.statusCode) else {
            throw CloudflareAvatarClientError.unexpectedStatus(http.statusCode)
        }

        struct UploadJSON: Decodable {
            let avatarHash: String?
            let byteSize: Int?
            let updatedAt: Int?
        }
        let decoded = try? JSONDecoder().decode(UploadJSON.self, from: responseData)
        let rawETag = http.value(forHTTPHeaderField: "ETag") ?? decoded?.avatarHash ?? encrypted.avatarHash
        let cleanedETag = Self.stripETagQuotes(rawETag)
        let receipt = AvatarUploadReceipt(
            avatarHash: (decoded?.avatarHash ?? encrypted.avatarHash).lowercased(),
            etag: cleanedETag.isEmpty ? encrypted.avatarHash : cleanedETag,
            byteSize: decoded?.byteSize ?? encrypted.byteSize,
            updatedAt: decoded?.updatedAt ?? timestamp
        )
        return (receipt: receipt, encrypted: encrypted)
    }

    /// Sends an authenticated conditional `GET /profile/avatar/:targetUserId` request.
    /// Handles `304 Not Modified`, `404`, and `200` (enforcing `<= 65,568 B` + AES-GCM AAD + SHA-256 + bomb check).
    public func fetchPeerAvatar(
        hubBaseURL: URL,
        callerUserId: String,
        targetUserId: String,
        avatarKeyData: Data,
        expectedHash: String,
        cachedETag: String? = nil,
        signingKey: Curve25519.Signing.PrivateKey,
        avatarGrantToken: String? = nil
    ) async throws -> PeerAvatarFetchResult {
        let validatedBase = try Self.validatedBaseURL(hubBaseURL)
        guard let safeCaller = PeerAvatarCache.sanitizeIdentifier(callerUserId),
              let safeTarget = PeerAvatarCache.sanitizeIdentifier(targetUserId) else {
            throw CloudflareAvatarClientError.invalidIdentifier
        }

        let path = "/profile/avatar/\(safeTarget)"
        guard let url = Self.endpointURL(base: validatedBase, path: path) else {
            throw CloudflareAvatarClientError.invalidEndpointURL
        }

        let timestamp = Int(nowProvider().timeIntervalSince1970)
        let nonce = UUID().uuidString.lowercased()
        let requestSig = try Self.signRequest(
            method: "GET",
            path: path,
            timestamp: timestamp,
            nonce: nonce,
            body: Data(),
            with: signingKey
        )

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(safeCaller, forHTTPHeaderField: "X-Taskaty-User")
        request.setValue(String(timestamp), forHTTPHeaderField: "X-Taskaty-Timestamp")
        request.setValue(nonce, forHTTPHeaderField: "X-Taskaty-Nonce")
        request.setValue(requestSig, forHTTPHeaderField: "X-Taskaty-Signature")
        if let cachedETag {
            let clean = Self.stripETagQuotes(cachedETag)
            if !clean.isEmpty {
                request.setValue("\"\(clean)\"", forHTTPHeaderField: "If-None-Match")
            }
        }
        if let avatarGrantToken, !avatarGrantToken.isEmpty {
            request.setValue(avatarGrantToken, forHTTPHeaderField: "X-Taskaty-Avatar-Grant")
        }

        let (responseData, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudflareAvatarClientError.invalidResponse
        }

        if http.statusCode == 304 {
            let headerETag = http.value(forHTTPHeaderField: "ETag").map(Self.stripETagQuotes) ?? ""
            let fallbackETag = cachedETag.map(Self.stripETagQuotes) ?? expectedHash.lowercased()
            return .notModified(etag: headerETag.isEmpty ? fallbackETag : headerETag)
        }
        if http.statusCode == 404 {
            return .notFound
        }
        try Self.checkErrorStatus(http.statusCode)
        guard http.statusCode == 200 else {
            throw CloudflareAvatarClientError.unexpectedStatus(http.statusCode)
        }
        guard responseData.count <= PeerAvatarCodec.maxCiphertextBytes else {
            throw CloudflareAvatarClientError.payloadTooLarge
        }

        let headerHash = http.value(forHTTPHeaderField: "X-Avatar-Hash")?.lowercased()
        let headerETag = http.value(forHTTPHeaderField: "ETag").map(Self.stripETagQuotes) ?? ""
        let resolvedHash = (headerHash?.count == 64 ? headerHash! : (headerETag.count == 64 ? headerETag.lowercased() : expectedHash.lowercased()))
        let mimeType = http.value(forHTTPHeaderField: "X-Avatar-Mime") ?? "image/jpeg"

        do {
            let result = try PeerAvatarCodec.decryptAndDecodeWithPlaintext(
                ciphertextBlob: responseData,
                avatarKeyData: avatarKeyData,
                ownerUserId: safeTarget,
                expectedHash: resolvedHash,
                mimeType: mimeType
            )
            return .updated(
                result.decoded,
                rawData: result.plaintext,
                etag: headerETag.isEmpty ? resolvedHash : headerETag
            )
        } catch let error as PeerAvatarCodecError {
            throw CloudflareAvatarClientError.codecError(error)
        }
    }

    /// Sends an authenticated `DELETE /profile/avatar` request removing the caller's D1 avatar row.
    public func deleteProfileAvatar(
        hubBaseURL: URL,
        userId: String,
        signingKey: Curve25519.Signing.PrivateKey
    ) async throws {
        let validatedBase = try Self.validatedBaseURL(hubBaseURL)
        guard let safeUserId = PeerAvatarCache.sanitizeIdentifier(userId) else {
            throw CloudflareAvatarClientError.invalidIdentifier
        }

        let path = "/profile/avatar"
        guard let url = Self.endpointURL(base: validatedBase, path: path) else {
            throw CloudflareAvatarClientError.invalidEndpointURL
        }

        let timestamp = Int(nowProvider().timeIntervalSince1970)
        let nonce = UUID().uuidString.lowercased()
        let requestSig = try Self.signRequest(
            method: "DELETE",
            path: path,
            timestamp: timestamp,
            nonce: nonce,
            body: Data(),
            with: signingKey
        )

        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue(safeUserId, forHTTPHeaderField: "X-Taskaty-User")
        request.setValue(String(timestamp), forHTTPHeaderField: "X-Taskaty-Timestamp")
        request.setValue(nonce, forHTTPHeaderField: "X-Taskaty-Nonce")
        request.setValue(requestSig, forHTTPHeaderField: "X-Taskaty-Signature")

        let (_, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudflareAvatarClientError.invalidResponse
        }
        try Self.checkErrorStatus(http.statusCode)
        guard (200...299).contains(http.statusCode) else {
            throw CloudflareAvatarClientError.unexpectedStatus(http.statusCode)
        }
    }

    // MARK: - Helpers

    /// Parses and validates a hub host/URL string, forcing `https://` for non-localhost hosts.
    public static func hubURL(fromHostOrURL raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            guard let url = URL(string: trimmed) else { return nil }
            return (try? validatedBaseURL(url))
        }
        guard let url = URL(string: "https://\(trimmed)") else { return nil }
        return (try? validatedBaseURL(url))
    }

    private static func validatedBaseURL(_ url: URL) throws -> URL {
        guard let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            throw CloudflareAvatarClientError.invalidEndpointURL
        }
        if scheme == "https" {
            return url
        }
        if scheme == "http" && (host == "127.0.0.1" || host == "localhost" || host == "::1") {
            return url
        }
        throw CloudflareAvatarClientError.insecureBaseURL
    }

    private static func endpointURL(base: URL, path: String) -> URL? {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.path = path
        components?.query = nil
        components?.fragment = nil
        return components?.url
    }

    private static func signRequest(
        method: String,
        path: String,
        timestamp: Int,
        nonce: String,
        body: Data,
        with signingKey: Curve25519.Signing.PrivateKey
    ) throws -> String {
        let bodyHash = PeerAvatarCodec.sha256Hex(body)
        let canonical = "\(method.uppercased())\n\(path)\n\(timestamp)\n\(nonce)\n\(bodyHash)"
        return try signingKey.signature(for: Data(canonical.utf8)).base64EncodedString()
    }

    private static func checkErrorStatus(_ code: Int) throws {
        switch code {
        case 401:
            throw CloudflareAvatarClientError.unauthorized
        case 403:
            throw CloudflareAvatarClientError.forbidden
        case 413:
            throw CloudflareAvatarClientError.payloadTooLarge
        default:
            break
        }
    }

    private static func stripETagQuotes(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("W/") {
            s = String(s.dropFirst(2))
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
}
