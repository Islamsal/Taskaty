import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TaskatyCore

@Suite("Balanced Wings Social Circle & Private 1:1 Reaction Isolation")
@MainActor
struct SocialCircleTests {
    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("SocialCircleTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func makeStore(tempDir: URL) -> TaskStore {
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        return TaskStore(persistence: persistence, startTimers: false)
    }

    @Test("addSocialFriend enforces strict uCode format, blocks self/duplicate, strips BiDi/controls, caps at 12, and rotateUserICode preserves friends")
    func addFriendValidationCapAndCodeRotation() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = makeStore(tempDir: tempDir)

        // Invalid formats (including ambiguous I, O, 0, 1)
        #expect(store.addSocialFriend(uCode: "") == .failure(.invalidCode))
        #expect(store.addSocialFriend(uCode: "hello") == .failure(.invalidCode))
        #expect(store.addSocialFriend(uCode: "TSK-IO01-AB") == .failure(.invalidCode))
        #expect(store.addSocialFriend(uCode: "TSK-ABCD-12") == .failure(.invalidCode))

        // Self-invite rejected
        #expect(store.addSocialFriend(uCode: store.settings.userICode) == .failure(.selfInvite))

        // Valid add with lowercase + BiDi + control chars + >40 char display name
        let overlongName = "  Maya\u{202E}\u{0000}\n" + String(repeating: "a", count: 55)
        let added = try store.addSocialFriend(uCode: "tsk-8p4r-29", displayName: overlongName).get()
        #expect(added.uCode == "TSK-8P4R-29")
        #expect(!added.displayName.contains("\u{202E}"))
        #expect(!added.displayName.contains("\u{0000}"))
        #expect(!added.displayName.contains("\n"))
        #expect(added.displayName.count <= SocialFriend.maxDisplayNameLength)

        // Duplicate rejected (case-insensitive)
        #expect(store.addSocialFriend(uCode: "TSK-8P4R-29", displayName: "Duplicate") == .failure(.duplicate))

        // Fill up to 12-friend cap
        let codes = [
            "TSK-2A3B-4C", "TSK-3D4E-5F", "TSK-4G5H-6J", "TSK-5K6L-7M",
            "TSK-6N7P-8Q", "TSK-7R8S-9T", "TSK-8U9V-2W", "TSK-9X2Y-3Z",
            "TSK-2B3C-4D", "TSK-3E4F-5G", "TSK-4H5J-6K"
        ]
        for (idx, code) in codes.enumerated() {
            if code == store.settings.userICode.uppercased() {
                // Guarantee distinct code in the rare chance of collision
                _ = try store.addSocialFriend(uCode: "TSK-9Z9Z-9Z", displayName: "Friend \(idx)").get()
            } else {
                _ = try store.addSocialFriend(uCode: code, displayName: "Friend \(idx)").get()
            }
        }
        #expect(store.socialState.friends.count == SocialCircleState.maxFriends)
        #expect(store.addSocialFriend(uCode: "TSK-7W7W-7W", displayName: "Overflow") == .failure(.circleFull))

        // Rotate user iCode -> guaranteed new valid code, all 12 friends preserved
        let oldCode = store.settings.userICode
        let newCode = store.rotateUserICode()
        #expect(newCode != oldCode)
        #expect(TaskTextSanitizer.isStrictICode(newCode))
        #expect(store.socialState.friends.count == SocialCircleState.maxFriends)
    }

    @Test("balancedWingFriends splits 0, 1, 2, 3, 4, 6 friends symmetrically across left & right wings")
    func balancedWingSplit() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = makeStore(tempDir: tempDir)

        #expect(store.balancedWingFriends.left.count == 0)
        #expect(store.balancedWingFriends.right.count == 0)

        let codes = ["TSK-AA22-3B", "TSK-CC44-5D", "TSK-EE66-7F", "TSK-GG88-9H", "TSK-JJ23-4K", "TSK-LL45-6M"]
        let f0 = try store.addSocialFriend(uCode: codes[0], displayName: "A").get()
        #expect(store.balancedWingFriends.left.map(\.id) == [f0.id])
        #expect(store.balancedWingFriends.right.isEmpty)

        let f1 = try store.addSocialFriend(uCode: codes[1], displayName: "B").get()
        #expect(store.balancedWingFriends.left.map(\.id) == [f0.id])
        #expect(store.balancedWingFriends.right.map(\.id) == [f1.id])

        let f2 = try store.addSocialFriend(uCode: codes[2], displayName: "C").get()
        #expect(store.balancedWingFriends.left.map(\.id) == [f0.id, f1.id])
        #expect(store.balancedWingFriends.right.map(\.id) == [f2.id])

        let f3 = try store.addSocialFriend(uCode: codes[3], displayName: "D").get()
        #expect(store.balancedWingFriends.left.map(\.id) == [f0.id, f1.id])
        #expect(store.balancedWingFriends.right.map(\.id) == [f2.id, f3.id])

        // 5 & 6 friends still display at most 4 in top wings (2L / 2R)
        _ = try store.addSocialFriend(uCode: codes[4], displayName: "E").get()
        _ = try store.addSocialFriend(uCode: codes[5], displayName: "F").get()
        #expect(store.balancedWingFriends.left.map(\.id) == [f0.id, f1.id])
        #expect(store.balancedWingFriends.right.map(\.id) == [f2.id, f3.id])
    }

    @Test("Private 1:1 reaction isolation: Maya and Omar reactions never cross-leak or aggregate")
    func privateOneToOneReactionIsolation() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = makeStore(tempDir: tempDir)

        let maya = try store.addSocialFriend(uCode: "TSK-MAYA-22", displayName: "Maya").get()
        let omar = try store.addSocialFriend(uCode: "TSK-SMAR-33", displayName: "Omar").get()

        // Incoming reactions strictly isolated 1:1
        store.recordIncomingReaction(.fire, fromFriendId: maya.id)
        store.recordIncomingReaction(.muscle, fromFriendId: omar.id)

        let mayaState = try #require(store.socialState.friends.first { $0.id == maya.id })
        let omarState = try #require(store.socialState.friends.first { $0.id == omar.id })
        #expect(mayaState.friendReactionToMe == .fire)
        #expect(omarState.friendReactionToMe == .muscle)

        // Outgoing reactions strictly isolated 1:1
        store.setMyReaction(.heart, forFriendId: maya.id)
        store.setMyReaction(.coffee, forFriendId: omar.id)

        let payloadForMaya = try #require(store.socialState.scopedReactionPayload(forFriendId: maya.id))
        let payloadForOmar = try #require(store.socialState.scopedReactionPayload(forFriendId: omar.id))
        #expect(payloadForMaya == ScopedFriendReactionPayload(friendId: maya.id, recipientVisibleReaction: .heart))
        #expect(payloadForOmar == ScopedFriendReactionPayload(friendId: omar.id, recipientVisibleReaction: .coffee))
        #expect(payloadForMaya.recipientVisibleReaction != .muscle)
        #expect(payloadForMaya.recipientVisibleReaction != .coffee)
        #expect(payloadForOmar.recipientVisibleReaction != .fire)
        #expect(payloadForOmar.recipientVisibleReaction != .heart)

        // Unknown friend ID yields nil payload
        #expect(store.socialState.scopedReactionPayload(forFriendId: UUID()) == nil)

        // Switching reaction for Maya never touches Omar
        store.setMyReaction(.clap, forFriendId: maya.id)
        #expect(store.socialState.friends.first { $0.id == maya.id }?.myReactionToFriend == .clap)
        #expect(store.socialState.friends.first { $0.id == omar.id }?.myReactionToFriend == .coffee)

        // Tapping same emoji toggles off strictly on Maya
        store.setMyReaction(.clap, forFriendId: maya.id)
        #expect(store.socialState.friends.first { $0.id == maya.id }?.myReactionToFriend == nil)
        #expect(store.socialState.friends.first { $0.id == omar.id }?.myReactionToFriend == .coffee)
    }

    @Test("Social actions (connection mode, snapshot, nudge, cadence, remove) and lossy JSON persistence / legacy fallback")
    func actionsAndLossyPersistence() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, startTimers: false)

        store.setSocialConnectionMode(.cloudflare, hubHost: "taskaty-hub.eso.workers.dev")
        let friend = try store.addSocialFriend(uCode: "TSK-N8RA-44", displayName: "Nora").get()
        store.sendTaskSnapshot(toFriendId: friend.id)
        store.sendNudge(.rootingForYou, toFriendId: friend.id)
        store.updateFriendReportCadence(.daily, includeTaskTitles: true, forFriendId: friend.id)
        store.setMyReaction(.party, forFriendId: friend.id)
        store.recordIncomingReaction(.fire, fromFriendId: friend.id)

        // Reload from disk verifies persistence
        let reloaded = TaskStore(persistence: persistence, startTimers: false)
        #expect(reloaded.socialState.connectionMode == .cloudflare)
        #expect(reloaded.socialState.connectedHubHost == "taskaty-hub.eso.workers.dev")
        let loadedFriend = try #require(reloaded.socialState.friends.first)
        #expect(loadedFriend.uCode == "TSK-N8RA-44")
        #expect(loadedFriend.lastSnapshotSentAt != nil)
        #expect(loadedFriend.lastNudgeSent == .rootingForYou)
        #expect(loadedFriend.lastNudgeSentAt != nil)
        #expect(loadedFriend.reportCadence == .daily)
        #expect(loadedFriend.includeTaskTitles == true)
        #expect(loadedFriend.myReactionToFriend == .party)
        #expect(loadedFriend.friendReactionToMe == .fire)

        // Disconnect clears connectedHubHost
        reloaded.setSocialConnectionMode(.disconnected, hubHost: "should-be-cleared.example")
        #expect(reloaded.socialState.connectedHubHost == nil)

        reloaded.removeSocialFriend(id: loadedFriend.id)
        #expect(reloaded.socialState.friends.isEmpty)

        // Legacy state.json without socialState decodes to clean disconnected empty state
        let legacyJSON = Data(#"{"schemaVersion":1,"tasks":[],"archivedTasks":[]}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(PersistedState.self, from: legacyJSON)
        #expect(decodedLegacy.socialState == SocialCircleState())

        // Legacy removed modes ("friendHub", "privateKey") decode safely to .disconnected
        for removedMode in ["friendHub", "privateKey"] {
            let legacyModeJSON = Data(#"{"connectionMode":"\#(removedMode)","connectedHubHost":"old.workers.dev","friends":[]}"#.utf8)
            let decodedRemoved = try JSONDecoder().decode(SocialCircleState.self, from: legacyModeJSON)
            #expect(decodedRemoved.connectionMode == .disconnected)
            #expect(decodedRemoved.connectedHubHost == nil)
        }

        // Lossy JSON skips malformed friend & unknown enums while clamping counts
        let lossyJSON = Data("""
        {
          "connectionMode": "unknownMode",
          "connectedHubHost": "hub.workers.dev",
          "friends": [
            { "id": "not-a-uuid", "uCode": "TSK-BAD0-00" },
            { "id": "22222222-2222-2222-2222-222222222222", "uCode": "INVALID" },
            {
              "id": "33333333-3333-3333-3333-333333333333",
              "uCode": "TSK-LANA-55",
              "displayName": "Lana\\u202E",
              "completedToday": 9,
              "totalToday": 4,
              "reportCadence": "century",
              "myReactionToFriend": "unknownEmoji"
            }
          ]
        }
        """.utf8)
        let decodedLossy = try JSONDecoder().decode(SocialCircleState.self, from: lossyJSON)
        #expect(decodedLossy.connectionMode == .disconnected)
        #expect(decodedLossy.connectedHubHost == nil)
        #expect(decodedLossy.friends.count == 1)
        #expect(decodedLossy.friends[0].displayName == "Lana")
        #expect(decodedLossy.friends[0].completedToday == 4)
        #expect(decodedLossy.friends[0].totalToday == 4)
        #expect(decodedLossy.friends[0].reportCadence == .none)
        #expect(decodedLossy.friends[0].myReactionToFriend == nil)
    }

    // MARK: - PeerAvatarCodec & Pending Friend Invitations

    private func makeImageData(
        width: Int,
        height: Int,
        type: UTType = .png,
        includeEXIFAndGPS: Bool = false
    ) throws -> Data {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 0.95, green: 0.90, blue: 0.82, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
        let cgImage = context.makeImage()!

        let output = NSMutableData()
        let dest = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)!
        var props: [CFString: Any] = [:]
        if includeEXIFAndGPS {
            props[kCGImagePropertyExifDictionary] = [
                kCGImagePropertyExifUserComment: "SECRET-COMMENT",
                kCGImagePropertyExifLensModel: "SecretLens 50mm"
            ]
            props[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: 25.2048,
                kCGImagePropertyGPSLongitude: 55.2708,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitudeRef: "E"
            ]
            props[kCGImagePropertyTIFFDictionary] = [
                kCGImagePropertyTIFFMake: "SecretCam",
                kCGImagePropertyTIFFModel: "X9000"
            ]
        }
        if type == .jpeg {
            props[kCGImageDestinationLossyCompressionQuality] = 0.85
        }
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return output as Data
    }

    @Test("PeerAvatarCodec encodes 256×256 EXIF/GPS-free JPEG <= 64 KB and round-trips AES-GCM with strict AAD binding")
    func peerAvatarCodecRoundTripAndSecurity() throws {
        // Source 800×600 JPEG carrying EXIF, GPS, and TIFF metadata
        let sourceWithMetadata = try makeImageData(width: 800, height: 600, type: .jpeg, includeEXIFAndGPS: true)
        let crop = ProfileAvatarConfig(cropOffsetX: 0.25, cropOffsetY: -0.15, cropScale: 1.4)
        let encoded = try PeerAvatarCodec.encodePeerThumbnail(fromData: sourceWithMetadata, crop: crop)

        #expect(encoded.mimeType == "image/jpeg")
        #expect(encoded.pixelWidth == 256)
        #expect(encoded.pixelHeight == 256)
        #expect(encoded.data.count <= PeerAvatarCodec.maxPlaintextBytes)
        #expect(encoded.sha256Hex.count == 64)
        #expect(encoded.sha256Hex == PeerAvatarCodec.sha256Hex(encoded.data))

        // Verify ZERO EXIF / GPS / camera maker metadata remains!
        let checkSource = try #require(CGImageSourceCreateWithData(encoded.data as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(checkSource, 0, nil) as? [CFString: Any])
        #expect(props[kCGImagePropertyGPSDictionary] == nil)
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifUserComment] == nil)
        #expect(exif?[kCGImagePropertyExifLensModel] == nil)
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        #expect(tiff?[kCGImagePropertyTIFFMake] == nil)
        #expect(tiff?[kCGImagePropertyTIFFModel] == nil)

        // Encrypt & decrypt round-trip
        let encrypted = try PeerAvatarCodec.encrypt(encoded, ownerUserId: "uid_eso_001")
        #expect(encrypted.byteSize <= PeerAvatarCodec.maxCiphertextBytes)
        #expect(encrypted.avatarKeyData.count == 32)
        #expect(encrypted.ciphertextBlob != encoded.data)

        let decoded = try PeerAvatarCodec.decryptAndDecode(
            ciphertextBlob: encrypted.ciphertextBlob,
            avatarKeyData: encrypted.avatarKeyData,
            ownerUserId: "uid_eso_001",
            expectedHash: encrypted.avatarHash,
            mimeType: encrypted.mimeType
        )
        #expect(decoded.pixelWidth == 256)
        #expect(decoded.pixelHeight == 256)
        #expect(decoded.sha256Hex == encoded.sha256Hex)

        // Wrong ownerUserId (AAD mismatch) MUST fail
        #expect(throws: PeerAvatarCodecError.decryptionFailed) {
            try PeerAvatarCodec.decryptAndDecode(
                ciphertextBlob: encrypted.ciphertextBlob,
                avatarKeyData: encrypted.avatarKeyData,
                ownerUserId: "uid_other_999",
                expectedHash: encrypted.avatarHash,
                mimeType: encrypted.mimeType
            )
        }

        // Wrong mimeType (AAD mismatch) MUST fail
        #expect(throws: PeerAvatarCodecError.decryptionFailed) {
            try PeerAvatarCodec.decryptAndDecode(
                ciphertextBlob: encrypted.ciphertextBlob,
                avatarKeyData: encrypted.avatarKeyData,
                ownerUserId: "uid_eso_001",
                expectedHash: encrypted.avatarHash,
                mimeType: "image/png"
            )
        }

        // Tampered expectedHash MUST fail
        let fakeHash = String(repeating: "0", count: 64)
        #expect(throws: PeerAvatarCodecError.decryptionFailed) {
            try PeerAvatarCodec.decryptAndDecode(
                ciphertextBlob: encrypted.ciphertextBlob,
                avatarKeyData: encrypted.avatarKeyData,
                ownerUserId: "uid_eso_001",
                expectedHash: fakeHash,
                mimeType: encrypted.mimeType
            )
        }

        // Tampered ciphertext byte MUST fail
        var tampered = encrypted.ciphertextBlob
        tampered[tampered.count / 2] ^= 0xAA
        #expect(throws: PeerAvatarCodecError.decryptionFailed) {
            try PeerAvatarCodec.decryptAndDecode(
                ciphertextBlob: tampered,
                avatarKeyData: encrypted.avatarKeyData,
                ownerUserId: "uid_eso_001",
                expectedHash: encrypted.avatarHash,
                mimeType: encrypted.mimeType
            )
        }
    }

    @Test("PeerAvatarCodec defensively rejects fake PDF/SVG/HTML, >64 KB payloads, and >512×512 bombs")
    func peerAvatarCodecDefensiveRejections() throws {
        // Fake PDF / SVG / HTML magic bytes rejected
        #expect(throws: PeerAvatarCodecError.unsupportedMagicBytes) {
            try PeerAvatarCodec.decodeVerifiedAvatar(from: Data("%PDF-1.4\n%%EOF".utf8))
        }
        #expect(throws: PeerAvatarCodecError.unsupportedMagicBytes) {
            try PeerAvatarCodec.decodeVerifiedAvatar(from: Data("<svg xmlns='http://www.w3.org/2000/svg'></svg>".utf8))
        }
        #expect(throws: PeerAvatarCodecError.unsupportedMagicBytes) {
            try PeerAvatarCodec.decodeVerifiedAvatar(from: Data("<html><script>alert(1)</script></html>".utf8))
        }

        // >64 KB byte cap rejected before ImageIO
        let oversized = Data(repeating: 0xFF, count: PeerAvatarCodec.maxPlaintextBytes + 1)
        #expect(throws: PeerAvatarCodecError.exceedsByteLimit(actual: PeerAvatarCodec.maxPlaintextBytes + 1, limit: PeerAvatarCodec.maxPlaintextBytes)) {
            try PeerAvatarCodec.decodeVerifiedAvatar(from: oversized)
        }

        // 600×600 PNG (<64 KB solid color) rejected by pre-decode 512×512 bomb check
        let bombPNG = try makeImageData(width: 600, height: 600, type: .png)
        #expect(bombPNG.count <= PeerAvatarCodec.maxPlaintextBytes)
        #expect(throws: PeerAvatarCodecError.dimensionsOutOfBounds(width: 600, height: 600)) {
            try PeerAvatarCodec.decodeVerifiedAvatar(from: bombPNG)
        }

        // Hash mismatch rejected
        let validSmallPNG = try makeImageData(width: 64, height: 64, type: .png)
        #expect(throws: PeerAvatarCodecError.hashMismatch) {
            try PeerAvatarCodec.decodeVerifiedAvatar(from: validSmallPNG, expectedHash: String(repeating: "a", count: 64))
        }
    }

    @Test("PendingFriendInvite lifecycle: receive, validate, promote with avatar, decline, and legacy JSON fallback")
    func pendingFriendInviteLifecycle() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, startTimers: false)

        let rawJPEG = try makeImageData(width: 300, height: 300, type: .jpeg, includeEXIFAndGPS: true)
        let encoded = try PeerAvatarCodec.encodePeerThumbnail(fromData: rawJPEG, crop: ProfileAvatarConfig())

        // Self-invite rejected
        #expect(store.receivePendingInvite(uCode: store.settings.userICode, displayName: "Me") == .failure(.selfInvite))

        // Invalid code rejected
        #expect(store.receivePendingInvite(uCode: "TSK-IO01-XX", displayName: "Bad") == .failure(.invalidCode))

        // Valid invite with verified avatar stored cleanly
        let zara = try store.receivePendingInvite(
            uCode: "TSK-ZARA-7K",
            displayName: "Zara\u{202E}",
            requestedCadence: .weekly,
            avatarData: encoded.data
        ).get()
        #expect(zara.displayName == "Zara")
        #expect(zara.avatarData == encoded.data)
        #expect(zara.avatarHash == encoded.sha256Hex)

        // Duplicate pending invite rejected
        #expect(store.receivePendingInvite(uCode: "TSK-ZARA-7K", displayName: "Zara 2") == .failure(.duplicate))

        // Untrusted avatar bytes are stripped silently so bad payloads never persist
        let badBytesInvite = try store.receivePendingInvite(
            uCode: "TSK-NADR-3P",
            displayName: "Nader",
            requestedCadence: .daily,
            avatarData: Data("%PDF-1.4".utf8)
        ).get()
        #expect(badBytesInvite.avatarData == nil)
        #expect(badBytesInvite.avatarHash == nil)

        // Accept Zara -> promoted into friends WITH her verified avatar, removed from pendingInvites
        let accepted = try store.acceptPendingInvite(id: zara.id).get()
        #expect(accepted.uCode == "TSK-ZARA-7K")
        #expect(accepted.reportCadence == .weekly)
        #expect(accepted.avatarData == encoded.data)
        #expect(accepted.avatarHash == encoded.sha256Hex)
        #expect(!store.socialState.pendingInvites.contains { $0.id == zara.id })

        // Already-connected friend cannot re-invite
        #expect(store.receivePendingInvite(uCode: "TSK-ZARA-7K", displayName: "Zara") == .failure(.duplicate))

        // Decline Nader -> removed cleanly
        store.declinePendingInvite(id: badBytesInvite.id)
        #expect(store.socialState.pendingInvites.isEmpty)

        // Shareable profile avatar from local file
        let sourceURL = tempDir.appendingPathComponent("eso_source.jpg")
        try rawJPEG.write(to: sourceURL)
        let savedThumb = try store.updateShareableProfileAvatar(from: sourceURL, crop: ProfileAvatarConfig()).get()
        #expect(store.socialState.shareableProfileAvatarHash == savedThumb.sha256Hex)
        #expect(store.socialState.shareableProfileAvatarData == savedThumb.data)

        // Reload confirms persistence
        let reloaded = TaskStore(persistence: persistence, startTimers: false)
        #expect(reloaded.socialState.friends.first?.avatarHash == encoded.sha256Hex)
        #expect(reloaded.socialState.shareableProfileAvatarHash == savedThumb.sha256Hex)

        reloaded.clearShareableProfileAvatar()
        #expect(reloaded.socialState.shareableProfileAvatarData == nil)
        #expect(reloaded.socialState.shareableProfileAvatarHash == nil)

        // Backwards-compatible legacy SocialCircleState JSON without pendingInvites/avatarData
        let legacyJSON = Data("""
        {
          "connectionMode": "cloudflare",
          "connectedHubHost": "hub.workers.dev",
          "friends": [
            {
              "id": "44444444-4444-4444-4444-444444444444",
              "uCode": "TSK-MAYA-42",
              "displayName": "Maya",
              "completedToday": 3,
              "totalToday": 5
            }
          ]
        }
        """.utf8)
        let legacyState = try JSONDecoder().decode(SocialCircleState.self, from: legacyJSON)
        #expect(legacyState.pendingInvites.isEmpty)
        #expect(legacyState.shareableProfileAvatarData == nil)
        #expect(legacyState.friends.count == 1)
        #expect(legacyState.friends[0].avatarData == nil)
        #expect(legacyState.friends[0].avatarHash == nil)
    }
}
