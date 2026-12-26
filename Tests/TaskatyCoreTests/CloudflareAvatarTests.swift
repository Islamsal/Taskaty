import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TaskatyCore

private final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)

    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private var _handler: Handler

    init(handler: @escaping Handler) {
        self._handler = handler
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    func setHandler(_ handler: @escaping Handler) {
        lock.lock()
        defer { lock.unlock() }
        self._handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let handler: Handler = lock.withLock {
            _requests.append(request)
            return _handler
        }
        return try handler(request)
    }
}

private func makeHTTPResponse(url: URL, statusCode: Int, headers: [String: String] = [:]) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: headers)!
}

private func makeTestAvatarEncoded() throws -> EncodedPeerAvatar {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil, width: 320, height: 320, bitsPerComponent: 8,
        bytesPerRow: 320 * 4, space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setFillColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1.0)
    ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 320))
    let img = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    #expect(CGImageDestinationFinalize(dest))
    return try PeerAvatarCodec.encodePeerThumbnail(fromData: data as Data, crop: ProfileAvatarConfig())
}

@Suite("Cloudflare D1 Avatar Client, PeerAvatarCache & Wing Slots")
struct CloudflareAvatarTests {
    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("CloudflareAvatarTests-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("CloudflareAvatarClient enforces HTTPS (allowing localhost only) and validates upload/fetch/304/errors/delete")
    func clientEndToEndAndSecurity() async throws {
        let encoded = try makeTestAvatarEncoded()
        let signingKey = Curve25519.Signing.PrivateKey()
        let fixedNow = Date(timeIntervalSince1970: 1_760_000_000)

        let transport = MockHTTPTransport { req in
            let url = req.url!
            let method = req.httpMethod ?? "GET"
            let path = url.path

            if method == "PUT" && path == "/profile/avatar" {
                let user = req.value(forHTTPHeaderField: "X-Taskaty-User")!
                let ts = req.value(forHTTPHeaderField: "X-Taskaty-Timestamp")!
                let nonce = req.value(forHTTPHeaderField: "X-Taskaty-Nonce")!
                let reqSigB64 = req.value(forHTTPHeaderField: "X-Taskaty-Signature")!
                let avatarHash = req.value(forHTTPHeaderField: "X-Avatar-Hash")!
                let avatarSigB64 = req.value(forHTTPHeaderField: "X-Avatar-Sig")!
                let body = req.httpBody ?? Data()

                // Verify request Ed25519 signature
                let bodyHash = PeerAvatarCodec.sha256Hex(body)
                let canonical = "PUT\n/profile/avatar\n\(ts)\n\(nonce)\n\(bodyHash)"
                let reqSig = Data(base64Encoded: reqSigB64)!
                guard signingKey.publicKey.isValidSignature(reqSig, for: Data(canonical.utf8)) else {
                    return (Data(), makeHTTPResponse(url: url, statusCode: 401))
                }

                // Verify metadata X-Avatar-Sig
                let metaMsg = "taskaty-avatar-meta-v1\n\(user)\n\(avatarHash)\n\(body.count)"
                let metaSig = Data(base64Encoded: avatarSigB64)!
                guard signingKey.publicKey.isValidSignature(metaSig, for: Data(metaMsg.utf8)) else {
                    return (Data(), makeHTTPResponse(url: url, statusCode: 401))
                }

                let respJSON = Data(#"{"avatarHash":"\#(avatarHash)","byteSize":\#(body.count),"updatedAt":1760000000}"#.utf8)
                return (respJSON, makeHTTPResponse(url: url, statusCode: 200, headers: ["ETag": "\"\(avatarHash)\""]))
            }

            if method == "DELETE" && path == "/profile/avatar" {
                return (Data(#"{"ok":true,"deleted":true}"#.utf8), makeHTTPResponse(url: url, statusCode: 200))
            }

            return (Data(), makeHTTPResponse(url: url, statusCode: 404))
        }

        let client = CloudflareAvatarClient(transport: transport, nowProvider: { fixedNow })

        // Rejects insecure external HTTP
        await #expect(throws: CloudflareAvatarClientError.insecureBaseURL) {
            try await client.uploadProfileAvatar(
                hubBaseURL: URL(string: "http://evil.example")!,
                userId: "tsk-eso1-22",
                encoded: encoded,
                signingKey: signingKey
            )
        }
        // Allows localhost HTTP for local tests & HTTPS for production
        #expect(CloudflareAvatarClient.hubURL(fromHostOrURL: "http://127.0.0.1:8787") != nil)
        #expect(CloudflareAvatarClient.hubURL(fromHostOrURL: "taskaty-hub.eso.workers.dev")?.scheme == "https")
        #expect(CloudflareAvatarClient.hubURL(fromHostOrURL: "http://insecure.example.com") == nil)

        // Upload succeeds with valid Ed25519 request + metadata signatures
        let hubURL = URL(string: "https://taskaty-hub.eso.workers.dev")!
        let (receipt, encrypted) = try await client.uploadProfileAvatar(
            hubBaseURL: hubURL,
            userId: "tsk-eso1-22",
            encoded: encoded,
            signingKey: signingKey
        )
        #expect(receipt.avatarHash == encoded.sha256Hex)
        #expect(receipt.etag == encoded.sha256Hex)
        #expect(receipt.byteSize == encrypted.ciphertextBlob.count)

        // GET 200 returns decrypted 256×256 image + plaintext bytes
        transport.setHandler { req in
            let url = req.url!
            if req.value(forHTTPHeaderField: "If-None-Match") == "\"\(receipt.etag)\"" {
                return (Data(), makeHTTPResponse(url: url, statusCode: 304, headers: ["ETag": "\"\(receipt.etag)\""]))
            }
            return (
                encrypted.ciphertextBlob,
                makeHTTPResponse(url: url, statusCode: 200, headers: [
                    "ETag": "\"\(receipt.etag)\"",
                    "X-Avatar-Hash": encrypted.avatarHash,
                    "X-Avatar-Mime": encrypted.mimeType
                ])
            )
        }

        let fetched = try await client.fetchPeerAvatar(
            hubBaseURL: hubURL,
            callerUserId: "tsk-maya-42",
            targetUserId: "tsk-eso1-22",
            avatarKeyData: encrypted.avatarKeyData,
            expectedHash: encrypted.avatarHash,
            signingKey: signingKey
        )
        guard case .updated(let decoded, let rawData, let etag) = fetched else {
            Issue.record("Expected .updated result")
            return
        }
        #expect(decoded.pixelWidth == 256)
        #expect(rawData == encoded.data)
        #expect(etag == receipt.etag)

        // Conditional GET with If-None-Match returns .notModified
        let cached = try await client.fetchPeerAvatar(
            hubBaseURL: hubURL,
            callerUserId: "tsk-maya-42",
            targetUserId: "tsk-eso1-22",
            avatarKeyData: encrypted.avatarKeyData,
            expectedHash: encrypted.avatarHash,
            cachedETag: etag,
            signingKey: signingKey
        )
        guard case .notModified(let nmETag) = cached else {
            Issue.record("Expected .notModified result")
            return
        }
        #expect(nmETag == receipt.etag)

        // 403 Forbidden & 413 Payload Too Large & 404 Not Found
        transport.setHandler { req in (Data(), makeHTTPResponse(url: req.url!, statusCode: 403)) }
        await #expect(throws: CloudflareAvatarClientError.forbidden) {
            try await client.fetchPeerAvatar(
                hubBaseURL: hubURL, callerUserId: "stranger", targetUserId: "tsk-eso1-22",
                avatarKeyData: encrypted.avatarKeyData, expectedHash: encrypted.avatarHash, signingKey: signingKey
            )
        }

        transport.setHandler { req in (Data(), makeHTTPResponse(url: req.url!, statusCode: 413)) }
        await #expect(throws: CloudflareAvatarClientError.payloadTooLarge) {
            try await client.fetchPeerAvatar(
                hubBaseURL: hubURL, callerUserId: "stranger", targetUserId: "tsk-eso1-22",
                avatarKeyData: encrypted.avatarKeyData, expectedHash: encrypted.avatarHash, signingKey: signingKey
            )
        }

        transport.setHandler { req in (Data(), makeHTTPResponse(url: req.url!, statusCode: 404)) }
        let missing = try await client.fetchPeerAvatar(
            hubBaseURL: hubURL, callerUserId: "stranger", targetUserId: "tsk-eso1-22",
            avatarKeyData: encrypted.avatarKeyData, expectedHash: encrypted.avatarHash, signingKey: signingKey
        )
        guard case .notFound = missing else {
            Issue.record("Expected .notFound result")
            return
        }

        // DELETE 200 succeeds
        transport.setHandler { req in (Data(#"{"ok":true}"#.utf8), makeHTTPResponse(url: req.url!, statusCode: 200)) }
        try await client.deleteProfileAvatar(hubBaseURL: hubURL, userId: "tsk-eso1-22", signingKey: signingKey)
    }

    @Test("PeerAvatarCache enforces 0700/0600 permissions, ETag lookup, path-traversal defense, and 64-entry LRU")
    func peerAvatarCacheSecurityAndLRU() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let encoded = try makeTestAvatarEncoded()
        let cache = PeerAvatarCache(baseDirectoryURL: tempDir)

        try cache.store(data: encoded.data, etag: "\"\(encoded.sha256Hex)\"", avatarHash: encoded.sha256Hex, forPeerId: "TSK-MAYA-42")
        let entry = try #require(cache.cachedEntry(forPeerId: "tsk-maya-42"))
        #expect(entry.data == encoded.data)
        #expect(entry.etag == encoded.sha256Hex)

        // POSIX permissions 0700 dir / 0600 index
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: cache.cacheDirectoryURL.path)
        #expect((dirAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        let idxURL = cache.cacheDirectoryURL.appendingPathComponent(PeerAvatarCache.indexFileName)
        let idxAttrs = try FileManager.default.attributesOfItem(atPath: idxURL.path)
        #expect((idxAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        // Path traversal rejected
        #expect(throws: PeerAvatarCodecError.unreadableSource) {
            try cache.store(data: encoded.data, etag: encoded.sha256Hex, avatarHash: encoded.sha256Hex, forPeerId: "../../etc/passwd")
        }
        #expect(cache.cachedEntry(forPeerId: "../../etc/passwd") == nil)

        // Fill past 64-entry cap -> oldest evicted cleanly
        for i in 0..<70 {
            try cache.store(data: encoded.data, etag: encoded.sha256Hex, avatarHash: encoded.sha256Hex, forPeerId: "peer-\(i)")
        }
        #expect(cache.cachedEntry(forPeerId: "tsk-maya-42") == nil)
        #expect(cache.cachedEntry(forPeerId: "peer-69") != nil)

        cache.clearAll()
        #expect(cache.cachedEntry(forPeerId: "peer-69") == nil)
    }

    @Test("TaskStore.balancedWingSlots keeps pending invites visible symmetrically alongside accepted friends")
    @MainActor
    func balancedWingSlotsSymmetry() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = TaskStore(persistence: PersistenceManager(baseDirectoryURL: tempDir), startTimers: false)

        // 0F + 0P
        #expect(store.balancedWingSlots.left.isEmpty)
        #expect(store.balancedWingSlots.right.isEmpty)

        // 2F + 1P -> Maya (L), Omar + Zara pending (R)
        let maya = try store.addSocialFriend(uCode: "TSK-MAYA-42", displayName: "Maya").get()
        let omar = try store.addSocialFriend(uCode: "TSK-QMRX-88", displayName: "Omar").get()
        let zara = try store.receivePendingInvite(uCode: "TSK-ZARA-7K", displayName: "Zara").get()

        let slots2F1P = store.balancedWingSlots
        #expect(slots2F1P.left.map(\.uCode) == [maya.uCode])
        #expect(slots2F1P.right.map(\.uCode) == [omar.uCode, zara.uCode])
        #expect(slots2F1P.right.last?.isPending == true)

        // 4F + 2P -> ALL 4 friends + BOTH pending invites visible (3L / 3R)
        _ = try store.addSocialFriend(uCode: "TSK-AA22-3B", displayName: "F3").get()
        _ = try store.addSocialFriend(uCode: "TSK-CC44-5D", displayName: "F4").get()
        _ = try store.receivePendingInvite(uCode: "TSK-NADR-3P", displayName: "Nader").get()

        let slots4F2P = store.balancedWingSlots
        #expect(slots4F2P.left.count == 3)
        #expect(slots4F2P.right.count == 3)
        let allVisible = slots4F2P.left + slots4F2P.right
        #expect(allVisible.filter(\.isPending).count == 2)
    }

    @Test("TaskStore syncOwnProfileAvatarToD1, refreshPeerAvatarFromD1 (304 cache), and legacy JSON fallback")
    @MainActor
    func taskStoreD1AvatarSyncLifecycle() async throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let encoded = try makeTestAvatarEncoded()
        let sourceURL = tempDir.appendingPathComponent("eso.png")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try encoded.data.write(to: sourceURL)

        let transport = MockHTTPTransport { req in
            let url = req.url!
            if req.httpMethod == "PUT" {
                let hash = req.value(forHTTPHeaderField: "X-Avatar-Hash")!
                let body = req.httpBody ?? Data()
                let json = Data(#"{"avatarHash":"\#(hash)","byteSize":\#(body.count),"updatedAt":1760000100}"#.utf8)
                return (json, makeHTTPResponse(url: url, statusCode: 200, headers: ["ETag": "\"\(hash)\""]))
            }
            return (Data(), makeHTTPResponse(url: url, statusCode: 404))
        }

        let cache = PeerAvatarCache(baseDirectoryURL: tempDir)
        let client = CloudflareAvatarClient(transport: transport)
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(
            persistence: persistence,
            peerAvatarCache: cache,
            cloudflareAvatarClient: client,
            startTimers: false
        )

        store.setSocialConnectionMode(.cloudflare, hubHost: "taskaty-hub.eso.workers.dev")
        _ = try store.updateShareableProfileAvatar(from: sourceURL, crop: ProfileAvatarConfig()).get()

        let synced = await store.syncOwnProfileAvatarToD1()
        #expect(synced == true)
        #expect(store.socialState.profileAvatarSyncState == .synced)
        #expect(store.socialState.profileAvatarETag == encoded.sha256Hex)
        #expect(store.socialState.shareableProfileAvatarKeyData?.count == 32)

        // Refresh friend's encrypted avatar (200 -> cached -> 304)
        let friend = try store.addSocialFriend(uCode: "TSK-MAYA-42", displayName: "Maya").get()
        let peerEncrypted = try PeerAvatarCodec.encrypt(encoded, ownerUserId: "tsk-maya-42")
        transport.setHandler { req in
            let url = req.url!
            if req.value(forHTTPHeaderField: "If-None-Match") == "\"\(peerEncrypted.avatarHash)\"" {
                return (Data(), makeHTTPResponse(url: url, statusCode: 304, headers: ["ETag": "\"\(peerEncrypted.avatarHash)\""]))
            }
            return (
                peerEncrypted.ciphertextBlob,
                makeHTTPResponse(url: url, statusCode: 200, headers: [
                    "ETag": "\"\(peerEncrypted.avatarHash)\"",
                    "X-Avatar-Hash": peerEncrypted.avatarHash,
                    "X-Avatar-Mime": peerEncrypted.mimeType
                ])
            )
        }

        let firstFetch = await store.refreshPeerAvatarFromD1(
            friendId: friend.id,
            avatarKeyData: peerEncrypted.avatarKeyData,
            expectedHash: peerEncrypted.avatarHash
        )
        #expect(firstFetch == true)
        #expect(store.socialState.friends.first?.avatarHash == encoded.sha256Hex)
        #expect(cache.cachedEntry(forPeerId: "tsk-maya-42")?.etag == peerEncrypted.avatarHash)

        let secondFetch = await store.refreshPeerAvatarFromD1(
            friendId: friend.id,
            avatarKeyData: peerEncrypted.avatarKeyData,
            expectedHash: peerEncrypted.avatarHash
        )
        #expect(secondFetch == true)
        #expect(transport.requests.last?.value(forHTTPHeaderField: "If-None-Match") == "\"\(peerEncrypted.avatarHash)\"")

        // Delete from D1 resets sync state
        transport.setHandler { req in (Data(#"{"ok":true}"#.utf8), makeHTTPResponse(url: req.url!, statusCode: 200)) }
        await store.deleteOwnProfileAvatarFromD1()
        #expect(store.socialState.profileAvatarSyncState == .localOnly)
        #expect(store.socialState.profileAvatarETag == nil)

        // Legacy JSON without D1 sync metadata decodes cleanly
        let legacy = Data(#"{"connectionMode":"cloudflare","connectedHubHost":"hub.workers.dev","friends":[]}"#.utf8)
        let decoded = try JSONDecoder().decode(SocialCircleState.self, from: legacy)
        #expect(decoded.profileAvatarSyncState == .localOnly)
        #expect(decoded.profileAvatarETag == nil)
        #expect(decoded.shareableProfileAvatarKeyData == nil)
    }
}
