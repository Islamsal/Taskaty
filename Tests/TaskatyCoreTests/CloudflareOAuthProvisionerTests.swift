import CryptoKit
import Foundation
import Testing
@testable import TaskatyCore

private final class OAuthMockTransport: HTTPTransport, @unchecked Sendable {
    struct RecordedRequest: Sendable {
        let method: String
        let url: URL
        let bodyString: String
        let contentType: String
    }

    typealias Handler = @Sendable (RecordedRequest) throws -> (Data, HTTPURLResponse)

    private let lock = NSLock()
    private var _requests: [RecordedRequest] = []
    private var _handler: Handler

    init(handler: @escaping Handler) {
        self._handler = handler
    }

    var requests: [RecordedRequest] {
        lock.withLock { _requests }
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let recorded = RecordedRequest(
            method: request.httpMethod ?? "GET",
            url: request.url!,
            bodyString: String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "",
            contentType: request.value(forHTTPHeaderField: "Content-Type") ?? ""
        )
        let handler: Handler = lock.withLock {
            _requests.append(recorded)
            return _handler
        }
        return try handler(recorded)
    }
}

private func oauthHTTPResponse(_ url: URL, _ code: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
}

@Suite("Cloudflare OAuth 2.0 (PKCE) & Guaranteed Token Revocation")
struct CloudflareOAuthProvisionerTests {
    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("CloudflareOAuthTests-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("PKCE S256 challenge is valid and authorizeURL strictly omits offline_access")
    func pkceChallengeAndLeastPrivilegeScopes() throws {
        let provisioner = CloudflareOAuthProvisioner(transport: OAuthMockTransport { req in
            (Data(), oauthHTTPResponse(req.url, 500))
        })
        let challenge = try provisioner.beginAuthorization(clientId: "taskaty-desktop-client")

        // Verify SHA-256 S256 derivation matches verifier
        let expectedChallenge = CloudflareOAuthProvisioner.base64URL(
            Data(SHA256.hash(data: Data(challenge.codeVerifier.utf8)))
        )
        #expect(challenge.codeChallenge == expectedChallenge)
        #expect(challenge.state.count >= 40)

        let comps = try #require(URLComponents(url: challenge.authorizeURL, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["code_challenge"] == expectedChallenge)
        #expect(items["state"] == challenge.state)
        let scope = try #require(items["scope"])
        #expect(scope.contains("account:read"))
        #expect(scope.contains("workers_scripts:write"))
        #expect(scope.contains("d1:write"))
        #expect(!scope.contains("offline_access"))

        // API token template URL also strictly excludes R2/DNS/Billing
        let fallbackURL = CloudflareOAuthConfig.apiTokenTemplateURL().absoluteString
        #expect(fallbackURL.contains("account_settings"))
        #expect(fallbackURL.contains("workers_scripts"))
        #expect(fallbackURL.contains("d1"))
        #expect(!fallbackURL.contains("billing"))
    }

    @Test("CSRF state mismatch is rejected before any token exchange request")
    func stateMismatchRejectedBeforeNetwork() async throws {
        let transport = OAuthMockTransport { req in
            (Data(), oauthHTTPResponse(req.url, 200))
        }
        let provisioner = CloudflareOAuthProvisioner(transport: transport)
        let challenge = try provisioner.beginAuthorization(clientId: "taskaty-client")
        let badCallback = URL(string: "http://127.0.0.1:47821/callback?code=abc&state=evil-forged-state")!

        await #expect(throws: CloudflareProvisionError.stateMismatch) {
            try await provisioner.provisionAndRevoke(
                callbackURL: badCallback,
                challenge: challenge,
                clientId: "taskaty-client",
                workerSource: "export default {}",
                schemaSQL: "SELECT 1;",
                localUserId: "tsk-eso1-22",
                localSignPubKeyB64: "c2lnbg==",
                localBoxPubKeyB64: "Ym94"
            )
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("Happy path provisions taskaty-hub + taskaty-hub-db, IMMEDIATELY revokes OAuth token, and persists 0 tokens")
    @MainActor
    func fullHappyPathProvisionsAndRevokesImmediately() async throws {
        let secretToken = "cf_ephemeral_secret_token_987654321"
        let transport = OAuthMockTransport { req in
            let url = req.url
            let path = url.path
            if path == "/oauth2/token" {
                return (Data(#"{"access_token":"\#(secretToken)"}"#.utf8), oauthHTTPResponse(url, 200))
            }
            if path == "/client/v4/accounts" {
                return (Data(#"{"result":[{"id":"acc_123"}]}"#.utf8), oauthHTTPResponse(url, 200))
            }
            if path == "/client/v4/accounts/acc_123/workers/subdomain" && req.method == "GET" {
                return (Data(#"{"result":{"subdomain":"esospace"}}"#.utf8), oauthHTTPResponse(url, 200))
            }
            if path == "/client/v4/accounts/acc_123/d1/database" && req.method == "GET" {
                return (Data(#"{"result":[]}"#.utf8), oauthHTTPResponse(url, 200))
            }
            if path == "/client/v4/accounts/acc_123/d1/database" && req.method == "POST" {
                return (Data(#"{"result":{"uuid":"db_456"}}"#.utf8), oauthHTTPResponse(url, 200))
            }
            if path.hasSuffix("/d1/database/db_456/query") {
                return (Data(#"{"success":true}"#.utf8), oauthHTTPResponse(url, 200))
            }
            if path == "/client/v4/accounts/acc_123/workers/scripts/taskaty-hub" && req.method == "PUT" {
                #expect(req.bodyString.contains("taskaty-hub") || req.bodyString.contains("db_456"))
                return (Data(#"{"success":true}"#.utf8), oauthHTTPResponse(url, 200))
            }
            if path == "/client/v4/accounts/acc_123/workers/scripts/taskaty-hub/subdomain" && req.method == "POST" {
                return (Data(#"{"success":true}"#.utf8), oauthHTTPResponse(url, 200))
            }
            if path == "/oauth2/revoke" {
                #expect(req.bodyString.contains("token=\(secretToken)"))
                #expect(req.bodyString.contains("token_type_hint=access_token"))
                return (Data(), oauthHTTPResponse(url, 200))
            }
            return (Data(), oauthHTTPResponse(url, 404))
        }

        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let provisioner = CloudflareOAuthProvisioner(transport: transport)
        let store = TaskStore(
            persistence: persistence,
            cloudflareOAuthProvisioner: provisioner,
            startTimers: false
        )

        let challenge = try provisioner.beginAuthorization(clientId: "taskaty-client")
        let callback = URL(string: "http://127.0.0.1:47821/callback?code=validcode&state=\(challenge.state)")!

        let hubURL = try await store.completeCloudflareOAuth(
            callbackURL: callback,
            challenge: challenge,
            clientId: "taskaty-client",
            workerSource: "export default { fetch() { return new Response('ok'); } };",
            schemaSQL: "CREATE TABLE IF NOT EXISTS users (user_id TEXT PRIMARY KEY);"
        ).get()

        #expect(hubURL.absoluteString == "https://taskaty-hub.esospace.workers.dev")
        #expect(store.socialState.connectionMode == .cloudflare)
        #expect(store.socialState.connectedHubHost == "taskaty-hub.esospace.workers.dev")
        #expect(store.cloudflareProvisionStep == .connected)
        #expect(store.lastCloudflareTokenRevoked == true)

        // Confirm /oauth2/revoke was called LAST (after provisioning & key registration)
        #expect(transport.requests.last?.url.path == "/oauth2/revoke")

        // Confirm ZERO OAuth token bytes exist anywhere in persisted state.json
        let persistedRaw = try String(contentsOf: persistence.stateFileURL, encoding: .utf8)
        #expect(!persistedRaw.contains(secretToken))
        #expect(!persistedRaw.contains("access_token"))

        // Disconnect clears connection state cleanly without affecting local tasks/friends
        _ = try store.addSocialFriend(uCode: "TSK-MAYA-42", displayName: "Maya").get()
        store.disconnectCloudflare()
        #expect(store.socialState.connectionMode == .disconnected)
        #expect(store.socialState.connectedHubHost == nil)
        #expect(store.cloudflareProvisionStep == .idle)
        #expect(store.socialState.friends.count == 1)
    }

    @Test("Mid-provisioning failure (D1 500) STILL guarantees immediate POST /oauth2/revoke")
    func failureMidProvisioningStillRevokesToken() async throws {
        let secretToken = "cf_fail_path_token_123456"
        let transport = OAuthMockTransport { req in
            let path = req.url.path
            if path == "/oauth2/token" {
                return (Data(#"{"access_token":"\#(secretToken)"}"#.utf8), oauthHTTPResponse(req.url, 200))
            }
            if path == "/client/v4/accounts" {
                return (Data(#"{"result":[{"id":"acc_123"}]}"#.utf8), oauthHTTPResponse(req.url, 200))
            }
            if path == "/client/v4/accounts/acc_123/workers/subdomain" {
                return (Data(#"{"result":{"subdomain":"esospace"}}"#.utf8), oauthHTTPResponse(req.url, 200))
            }
            if path == "/client/v4/accounts/acc_123/d1/database" {
                return (Data(), oauthHTTPResponse(req.url, 500))
            }
            if path == "/oauth2/revoke" {
                #expect(req.bodyString.contains("token=\(secretToken)"))
                return (Data(), oauthHTTPResponse(req.url, 200))
            }
            return (Data(), oauthHTTPResponse(req.url, 404))
        }

        let provisioner = CloudflareOAuthProvisioner(transport: transport)
        let challenge = try provisioner.beginAuthorization(clientId: "taskaty-client")
        let callback = URL(string: "http://127.0.0.1:47821/callback?code=validcode&state=\(challenge.state)")!

        await #expect(throws: CloudflareProvisionError.databaseFailed(500)) {
            try await provisioner.provisionAndRevoke(
                callbackURL: callback,
                challenge: challenge,
                clientId: "taskaty-client",
                workerSource: "export default {}",
                schemaSQL: "SELECT 1;",
                localUserId: "tsk-eso1-22",
                localSignPubKeyB64: "c2lnbg==",
                localBoxPubKeyB64: "Ym94"
            )
        }
        // /oauth2/revoke MUST have been called even after the D1 500 error!
        #expect(transport.requests.last?.url.path == "/oauth2/revoke")
    }
}
