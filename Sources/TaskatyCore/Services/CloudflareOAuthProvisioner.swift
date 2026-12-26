import CryptoKit
import Foundation
import Security

/// Static configuration for Cloudflare OAuth 2.0 (PKCE) + least-privilege auto-provisioning.
/// Strictly omits `offline_access` so no long-lived refresh token is ever issued.
public enum CloudflareOAuthConfig {
    public static let authorizeEndpoint = URL(string: "https://dash.cloudflare.com/oauth2/auth")!
    public static let tokenEndpoint = URL(string: "https://dash.cloudflare.com/oauth2/token")!
    public static let revokeEndpoint = URL(string: "https://dash.cloudflare.com/oauth2/revoke")!
    public static let apiBaseURL = URL(string: "https://api.cloudflare.com/client/v4")!
    public static let leastPrivilegeScopes: [String] = ["account:read", "workers_scripts:write", "d1:write"]
    public static let workerName: String = "taskaty-hub"
    public static let databaseName: String = "taskaty-hub-db"
    public static let defaultRedirectURI: String = "http://127.0.0.1:47821/callback"

    /// Pre-filled Cloudflare API Token fallback URL scoped strictly to Account Settings Read,
    /// Workers Scripts Edit, and D1 Edit (no R2, DNS, or Billing access).
    public static func apiTokenTemplateURL() -> URL {
        let permissions = """
        [{"key":"account_settings","type":"read"},{"key":"workers_scripts","type":"edit"},{"key":"d1","type":"edit"}]
        """
        var comps = URLComponents(string: "https://dash.cloudflare.com/profile/api-tokens")!
        comps.queryItems = [
            URLQueryItem(name: "permissionGroupKeys", value: permissions),
            URLQueryItem(name: "name", value: "Taskaty Hub Setup")
        ]
        return comps.url!
    }
}

/// Ephemeral PKCE S256 challenge held in memory during a single 1-click OAuth authorization flow.
public struct CloudflareOAuthChallenge: Equatable, Sendable {
    public let state: String
    public let codeVerifier: String
    public let codeChallenge: String
    public let redirectURI: String
    public let authorizeURL: URL

    public init(
        state: String,
        codeVerifier: String,
        codeChallenge: String,
        redirectURI: String,
        authorizeURL: URL
    ) {
        self.state = state
        self.codeVerifier = codeVerifier
        self.codeChallenge = codeChallenge
        self.redirectURI = redirectURI
        self.authorizeURL = authorizeURL
    }
}

/// Result returned once `taskaty-hub` + `taskaty-hub-db` are provisioned AND the OAuth token is revoked.
public struct ProvisionedHubResult: Equatable, Sendable {
    public let hubBaseURL: URL
    public let accountId: String
    public let databaseId: String
    public let workerName: String
    public let tokenRevoked: Bool

    public init(
        hubBaseURL: URL,
        accountId: String,
        databaseId: String,
        workerName: String = CloudflareOAuthConfig.workerName,
        tokenRevoked: Bool
    ) {
        self.hubBaseURL = hubBaseURL
        self.accountId = accountId
        self.databaseId = databaseId
        self.workerName = workerName
        self.tokenRevoked = tokenRevoked
    }
}

/// Errors thrown during Cloudflare OAuth 2.0 PKCE setup or hub provisioning.
public enum CloudflareProvisionError: Error, Equatable, Sendable {
    case invalidRedirectURI
    case invalidCallbackURL
    case stateMismatch
    case missingAuthorizationCode
    case oauthError(String)
    case tokenExchangeFailed(Int)
    case accountLookupFailed(Int)
    case noAccountFound
    case subdomainFailed(Int)
    case databaseFailed(Int)
    case schemaFailed(Int)
    case workerDeployFailed(Int)
    case identityRegistrationFailed(Int)
    case invalidResponse
}

/// Zero-AppKit, strict-concurrency 1-click Cloudflare OAuth 2.0 (PKCE) provisioner.
/// Scoped exclusively to `taskaty-hub-db` and `taskaty-hub`, immediately revokes the OAuth access token
/// upon completion OR failure (`POST /oauth2/revoke`), and NEVER persists any Cloudflare OAuth token.
public struct CloudflareOAuthProvisioner: Sendable {
    private let transport: HTTPTransport

    public init(transport: HTTPTransport = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    // MARK: - Step 1: Begin PKCE Authorization

    /// Generates a CSPRNG S256 PKCE challenge and 256-bit CSRF state (strictly omitting `offline_access`).
    public func beginAuthorization(
        clientId: String,
        redirectURI: String = CloudflareOAuthConfig.defaultRedirectURI
    ) throws -> CloudflareOAuthChallenge {
        let trimmedClientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientId.isEmpty,
              let redirect = URL(string: redirectURI),
              let scheme = redirect.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = redirect.host?.lowercased(),
              (scheme == "https" || host == "127.0.0.1" || host == "localhost" || host == "::1") else {
            throw CloudflareProvisionError.invalidRedirectURI
        }

        let state = Self.randomBase64URL(byteCount: 32)
        let verifier = Self.randomBase64URL(byteCount: 32)
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))

        var comps = URLComponents(url: CloudflareOAuthConfig.authorizeEndpoint, resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: trimmedClientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: CloudflareOAuthConfig.leastPrivilegeScopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let authorizeURL = comps.url else {
            throw CloudflareProvisionError.invalidRedirectURI
        }

        return CloudflareOAuthChallenge(
            state: state,
            codeVerifier: verifier,
            codeChallenge: challenge,
            redirectURI: redirectURI,
            authorizeURL: authorizeURL
        )
    }

    // MARK: - Step 2: Provision & Guaranteed Immediate Revocation

    /// Validates callback CSRF state in constant time, exchanges the PKCE code, provisions ONLY
    /// `taskaty-hub-db` and `taskaty-hub`, registers local identity public keys, and IMMEDIATELY
    /// revokes the OAuth access token on BOTH success and failure paths.
    public func provisionAndRevoke(
        callbackURL: URL,
        challenge: CloudflareOAuthChallenge,
        clientId: String,
        workerSource: String,
        schemaSQL: String,
        localUserId: String,
        localSignPubKeyB64: String,
        localBoxPubKeyB64: String,
        onStep: (@Sendable (CloudflareProvisionStep) -> Void)? = nil
    ) async throws -> ProvisionedHubResult {
        guard let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
              let items = comps.queryItems else {
            throw CloudflareProvisionError.invalidCallbackURL
        }

        let queryMap = Dictionary(items.compactMap { item in
            item.value.map { (item.name, $0) }
        }, uniquingKeysWith: { first, _ in first })

        guard let returnedState = queryMap["state"],
              Self.constantTimeEquals(returnedState, challenge.state) else {
            throw CloudflareProvisionError.stateMismatch
        }
        if let oauthErr = queryMap["error"] {
            throw CloudflareProvisionError.oauthError(oauthErr)
        }
        guard let code = queryMap["code"], !code.isEmpty else {
            throw CloudflareProvisionError.missingAuthorizationCode
        }

        onStep?(.authorizing)
        let accessToken = try await exchangeAuthorizationCode(
            code: code,
            challenge: challenge,
            clientId: clientId
        )

        do {
            onStep?(.provisioning)
            let accountId = try await fetchAccountId(accessToken: accessToken)
            let subdomain = try await ensureWorkersSubdomain(accountId: accountId, accessToken: accessToken)
            let databaseId = try await ensureDatabase(accountId: accountId, accessToken: accessToken)
            try await executeQuery(
                accountId: accountId,
                databaseId: databaseId,
                sql: schemaSQL,
                params: [],
                accessToken: accessToken,
                failureError: CloudflareProvisionError.schemaFailed
            )
            try await deployWorkerScript(
                accountId: accountId,
                databaseId: databaseId,
                workerSource: workerSource,
                accessToken: accessToken
            )
            try await enableWorkerSubdomainRoute(accountId: accountId, accessToken: accessToken)
            let nowEpoch = Int(Date().timeIntervalSince1970)
            let registerSQL = """
            INSERT OR REPLACE INTO users (user_id, sign_pub_key, box_pub_key, created_at) VALUES (?1, ?2, ?3, ?4);
            """
            try await executeQuery(
                accountId: accountId,
                databaseId: databaseId,
                sql: registerSQL,
                params: [localUserId, localSignPubKeyB64, localBoxPubKeyB64, String(nowEpoch)],
                accessToken: accessToken,
                failureError: CloudflareProvisionError.identityRegistrationFailed
            )

            onStep?(.revokingToken)
            let revoked = await revokeToken(accessToken, clientId: clientId)
            guard let hubBaseURL = URL(string: "https://\(CloudflareOAuthConfig.workerName).\(subdomain).workers.dev") else {
                throw CloudflareProvisionError.invalidResponse
            }
            onStep?(.connected)
            return ProvisionedHubResult(
                hubBaseURL: hubBaseURL,
                accountId: accountId,
                databaseId: databaseId,
                workerName: CloudflareOAuthConfig.workerName,
                tokenRevoked: revoked
            )
        } catch {
            // GUARANTEE immediate revocation even when any provisioning step fails.
            onStep?(.revokingToken)
            _ = await revokeToken(accessToken, clientId: clientId)
            onStep?(.failed)
            throw error
        }
    }

    /// Immediately revokes a Cloudflare OAuth access token (`POST /oauth2/revoke`).
    @discardableResult
    public func revokeToken(_ token: String, clientId: String) async -> Bool {
        guard !token.isEmpty else { return false }
        var request = URLRequest(url: CloudflareOAuthConfig.revokeEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncode([
            ("token", token),
            ("token_type_hint", "access_token"),
            ("client_id", clientId)
        ])
        do {
            let (_, response) = try await transport.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200...299).contains(http.statusCode)
        } catch {
            return false
        }
    }

    // MARK: - Cloudflare API Calls

    private func exchangeAuthorizationCode(
        code: String,
        challenge: CloudflareOAuthChallenge,
        clientId: String
    ) async throws -> String {
        var request = URLRequest(url: CloudflareOAuthConfig.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncode([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("client_id", clientId),
            ("redirect_uri", challenge.redirectURI),
            ("code_verifier", challenge.codeVerifier)
        ])

        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudflareProvisionError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw CloudflareProvisionError.tokenExchangeFailed(http.statusCode)
        }

        struct TokenResponse: Decodable {
            let access_token: String
        }
        guard let decoded = try? JSONDecoder().decode(TokenResponse.self, from: data),
              !decoded.access_token.isEmpty else {
            throw CloudflareProvisionError.invalidResponse
        }
        return decoded.access_token
    }

    private func fetchAccountId(accessToken: String) async throws -> String {
        let url = CloudflareOAuthConfig.apiBaseURL.appendingPathComponent("accounts")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudflareProvisionError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw CloudflareProvisionError.accountLookupFailed(http.statusCode)
        }

        struct AccountsEnvelope: Decodable {
            struct Account: Decodable { let id: String }
            let result: [Account]
        }
        guard let decoded = try? JSONDecoder().decode(AccountsEnvelope.self, from: data) else {
            throw CloudflareProvisionError.invalidResponse
        }
        guard let first = decoded.result.first, !first.id.isEmpty else {
            throw CloudflareProvisionError.noAccountFound
        }
        return first.id
    }

    private func ensureWorkersSubdomain(accountId: String, accessToken: String) async throws -> String {
        let url = CloudflareOAuthConfig.apiBaseURL
            .appendingPathComponent("accounts")
            .appendingPathComponent(accountId)
            .appendingPathComponent("workers/subdomain")

        struct SubdomainEnvelope: Decodable {
            struct Body: Decodable { let subdomain: String }
            let result: Body?
        }

        var getReq = URLRequest(url: url)
        getReq.httpMethod = "GET"
        getReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (getData, getResp) = try await transport.data(for: getReq)
        guard let http = getResp as? HTTPURLResponse else {
            throw CloudflareProvisionError.invalidResponse
        }
        if (200...299).contains(http.statusCode),
           let decoded = try? JSONDecoder().decode(SubdomainEnvelope.self, from: getData),
           let sub = decoded.result?.subdomain, !sub.isEmpty {
            return sub
        }
        if http.statusCode != 404 {
            throw CloudflareProvisionError.subdomainFailed(http.statusCode)
        }

        // Claim a clean unique subdomain when the account has none yet.
        let suffix = Self.randomLowerHex(byteCount: 4)
        let desired = "taskaty-\(suffix)"
        var putReq = URLRequest(url: url)
        putReq.httpMethod = "PUT"
        putReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        putReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        putReq.httpBody = try JSONSerialization.data(withJSONObject: ["subdomain": desired])

        let (putData, putResp) = try await transport.data(for: putReq)
        guard let putHTTP = putResp as? HTTPURLResponse else {
            throw CloudflareProvisionError.invalidResponse
        }
        guard (200...299).contains(putHTTP.statusCode) else {
            throw CloudflareProvisionError.subdomainFailed(putHTTP.statusCode)
        }
        if let decoded = try? JSONDecoder().decode(SubdomainEnvelope.self, from: putData),
           let sub = decoded.result?.subdomain, !sub.isEmpty {
            return sub
        }
        return desired
    }

    private func ensureDatabase(accountId: String, accessToken: String) async throws -> String {
        let url = CloudflareOAuthConfig.apiBaseURL
            .appendingPathComponent("accounts")
            .appendingPathComponent(accountId)
            .appendingPathComponent("d1/database")

        struct ListEnvelope: Decodable {
            struct DB: Decodable { let uuid: String; let name: String }
            let result: [DB]
        }

        var listReq = URLRequest(url: url)
        listReq.httpMethod = "GET"
        listReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (listData, listResp) = try await transport.data(for: listReq)
        guard let listHTTP = listResp as? HTTPURLResponse else {
            throw CloudflareProvisionError.invalidResponse
        }
        guard (200...299).contains(listHTTP.statusCode) else {
            throw CloudflareProvisionError.databaseFailed(listHTTP.statusCode)
        }

        if let decoded = try? JSONDecoder().decode(ListEnvelope.self, from: listData),
           let existing = decoded.result.first(where: { $0.name == CloudflareOAuthConfig.databaseName }) {
            return existing.uuid
        }

        var createReq = URLRequest(url: url)
        createReq.httpMethod = "POST"
        createReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        createReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        createReq.httpBody = try JSONSerialization.data(withJSONObject: ["name": CloudflareOAuthConfig.databaseName])

        let (createData, createResp) = try await transport.data(for: createReq)
        guard let createHTTP = createResp as? HTTPURLResponse else {
            throw CloudflareProvisionError.invalidResponse
        }
        guard (200...299).contains(createHTTP.statusCode) else {
            throw CloudflareProvisionError.databaseFailed(createHTTP.statusCode)
        }

        struct CreateEnvelope: Decodable {
            struct DB: Decodable { let uuid: String }
            let result: DB
        }
        guard let created = try? JSONDecoder().decode(CreateEnvelope.self, from: createData),
              !created.result.uuid.isEmpty else {
            throw CloudflareProvisionError.invalidResponse
        }
        return created.result.uuid
    }

    private func executeQuery(
        accountId: String,
        databaseId: String,
        sql: String,
        params: [String],
        accessToken: String,
        failureError: (Int) -> CloudflareProvisionError
    ) async throws {
        let url = CloudflareOAuthConfig.apiBaseURL
            .appendingPathComponent("accounts")
            .appendingPathComponent(accountId)
            .appendingPathComponent("d1/database")
            .appendingPathComponent(databaseId)
            .appendingPathComponent("query")

        var payload: [String: Any] = ["sql": sql]
        if !params.isEmpty {
            payload["params"] = params
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (_, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudflareProvisionError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw failureError(http.statusCode)
        }
    }

    private func deployWorkerScript(
        accountId: String,
        databaseId: String,
        workerSource: String,
        accessToken: String
    ) async throws {
        let url = CloudflareOAuthConfig.apiBaseURL
            .appendingPathComponent("accounts")
            .appendingPathComponent(accountId)
            .appendingPathComponent("workers/scripts")
            .appendingPathComponent(CloudflareOAuthConfig.workerName)

        let boundary = "----TaskatyBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let metadata: [String: Any] = [
            "main_module": "worker.js",
            "compatibility_date": "2026-01-01",
            "bindings": [
                ["type": "d1", "name": "DB", "id": databaseId]
            ]
        ]
        let metadataData = try JSONSerialization.data(withJSONObject: metadata)

        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"metadata\"\r\n".utf8))
        body.append(Data("Content-Type: application/json\r\n\r\n".utf8))
        body.append(metadataData)
        body.append(Data("\r\n--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"worker.js\"; filename=\"worker.js\"\r\n".utf8))
        body.append(Data("Content-Type: application/javascript+module\r\n\r\n".utf8))
        body.append(Data(workerSource.utf8))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (_, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudflareProvisionError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw CloudflareProvisionError.workerDeployFailed(http.statusCode)
        }
    }

    private func enableWorkerSubdomainRoute(accountId: String, accessToken: String) async throws {
        let url = CloudflareOAuthConfig.apiBaseURL
            .appendingPathComponent("accounts")
            .appendingPathComponent(accountId)
            .appendingPathComponent("workers/scripts")
            .appendingPathComponent(CloudflareOAuthConfig.workerName)
            .appendingPathComponent("subdomain")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["enabled": true])

        let (_, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudflareProvisionError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw CloudflareProvisionError.workerDeployFailed(http.statusCode)
        }
    }

    // MARK: - Crypto & Encoding Helpers

    private static func randomBase64URL(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return base64URL(Data(bytes))
    }

    private static func randomLowerHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8)
        let rhs = Array(b.utf8)
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for idx in 0..<lhs.count {
            diff |= lhs[idx] ^ rhs[idx]
        }
        return diff == 0
    }

    private static func formEncode(_ pairs: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = pairs.map { key, value in
            let ek = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let ev = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }
}
