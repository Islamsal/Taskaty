import Foundation
import Testing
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
}
