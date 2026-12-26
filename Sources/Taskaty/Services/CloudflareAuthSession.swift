import AppKit
import AuthenticationServices
import Foundation
import TaskatyCore

// MARK: - 1-Click Cloudflare OAuth 2.0 (PKCE) Browser Session

/// Launches Cloudflare's official OAuth 2.0 (PKCE) browser authorization via
/// `ASWebAuthenticationSession` (with `prefersEphemeralWebBrowserSession = false` so users
/// already signed into Cloudflare authorize in 1 click).
///
/// Strictly omits `offline_access`, never stores any Cloudflare OAuth token, and delegates
/// callback completion to `TaskStore.completeCloudflareOAuth(...)`, which unconditionally
/// calls `POST /oauth2/revoke` immediately after setup or failure.
/// Lightweight error wrapper for `CloudflareAuthSession` callbacks.
public struct CloudflareAuthSessionError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

@MainActor
public final class CloudflareAuthSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    public static let shared = CloudflareAuthSession()

    private var activeSession: ASWebAuthenticationSession?

    public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow()
    }

    /// Reads an optional registered OAuth Client ID from Info.plist or process environment.
    public static var configuredClientId: String? {
        if let info = Bundle.main.object(forInfoDictionaryKey: "TaskatyCloudflareClientID") as? String {
            let trimmed = info.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let env = ProcessInfo.processInfo.environment["TASKATY_CLOUDFLARE_CLIENT_ID"] {
            let trimmed = env.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    /// Reads an optional redirect URI override (must be `http://127.0.0.1`/localhost or `https://`).
    public static var configuredRedirectURI: String {
        if let info = Bundle.main.object(forInfoDictionaryKey: "TaskatyCloudflareRedirectURI") as? String {
            let trimmed = info.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return CloudflareOAuthConfig.defaultRedirectURI
    }

    /// Begins 1-click Cloudflare authorization.
    /// - When a Client ID is configured, opens `ASWebAuthenticationSession` with PKCE `S256`
    ///   and immediately provisions + revokes the OAuth token upon callback.
    /// - When running a local/open-source build with no registered OAuth Client ID, opens
    ///   Cloudflare's pre-filled least-privilege API token template URL in the browser.
    public func startConnect(
        store: TaskStore,
        workerSource: String = "",
        schemaSQL: String = "",
        onOutcome: @escaping (Result<Void, CloudflareAuthSessionError>) -> Void
    ) {
        guard let clientId = Self.configuredClientId else {
            NSWorkspace.shared.open(CloudflareOAuthConfig.apiTokenTemplateURL())
            onOutcome(.success(()))
            return
        }

        let provisioner = CloudflareOAuthProvisioner()
        let challenge: CloudflareOAuthChallenge
        do {
            challenge = try provisioner.beginAuthorization(
                clientId: clientId,
                redirectURI: Self.configuredRedirectURI
            )
        } catch {
            onOutcome(.failure(CloudflareAuthSessionError(error.localizedDescription)))
            return
        }

        let callbackScheme = URL(string: challenge.redirectURI)?.scheme
        let session = ASWebAuthenticationSession(
            url: challenge.authorizeURL,
            callbackURLScheme: callbackScheme
        ) { [weak self] callbackURL, error in
            Task { @MainActor in
                self?.activeSession = nil
                if let error {
                    onOutcome(.failure(CloudflareAuthSessionError(error.localizedDescription)))
                    return
                }
                guard let callbackURL else {
                    onOutcome(.failure(CloudflareAuthSessionError("Missing authorization callback URL.")))
                    return
                }
                let result = await store.completeCloudflareOAuth(
                    callbackURL: callbackURL,
                    challenge: challenge,
                    clientId: clientId,
                    workerSource: workerSource,
                    schemaSQL: schemaSQL
                )
                switch result {
                case .success:
                    onOutcome(.success(()))
                case .failure(let err):
                    onOutcome(.failure(CloudflareAuthSessionError(String(describing: err))))
                }
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        activeSession = session
        if !session.start() {
            activeSession = nil
            onOutcome(.failure(CloudflareAuthSessionError("Could not start Cloudflare browser authorization.")))
        }
    }

    public func cancel() {
        activeSession?.cancel()
        activeSession = nil
    }
}
