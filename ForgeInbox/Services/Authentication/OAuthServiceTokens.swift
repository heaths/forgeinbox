import Foundation
import os
import TangledKit

/// Gets service tokens with the session the user authorized in the browser.
///
/// The session is bound to a key on this Mac and stored only here. Its refresh token is single use,
/// and servers end a session whose refresh token is reused, so refreshes never overlap and each
/// result is saved before it's used.
actor OAuthServiceTokens: ServiceTokenProviding {
    private let accountID: UUID
    private let did: String
    private let flow: AuthorizationCodeFlow
    private let credentials: any CredentialStore
    private let session: URLSession
    private let nonces: DPoPNonces
    private let now: @Sendable () -> Date

    private var client: PDSClient?
    private var tokens: [NotificationMethod: ServiceToken] = [:]

    /// The old and new sessions of a refresh whose result couldn't be saved. The old one is still
    /// stored, but only the new one works.
    private var unsaved: (old: OAuthSession, new: OAuthSession)?

    // Work in progress, which concurrent callers wait on instead of starting their own.
    private var refreshing: Task<OAuthSession, any Error>?
    private var requests: [NotificationMethod: Task<ServiceToken, any Error>] = [:]

    /// Creates a provider.
    ///
    /// - Parameters:
    ///   - did: The account's DID, which finds its server.
    ///   - clientID: The client ID the session was issued to.
    ///   - credentials: Where the session is stored, which must not sync.
    ///   - now: The clock, which tests replace.
    init(accountID: UUID, did: String, clientID: String, credentials: any CredentialStore, session: URLSession,
         now: @escaping @Sendable () -> Date = { .now }) {
        self.accountID = accountID
        self.did = did
        self.credentials = credentials
        self.session = session
        self.now = now
        nonces = DPoPNonces()
        flow = AuthorizationCodeFlow(clientID: clientID, redirectURI: AppConfiguration.tangledRedirectURI, session: session, nonces: nonces)
    }

    func token(for method: NotificationMethod) async throws -> ServiceToken {
        if let token = tokens[method], token.expiresAt.timeIntervalSince(now()) > 60 { return token }
        if let request = requests[method] { return try await request.value }

        let request = Task { try await requestToken(for: method) }
        requests[method] = request
        defer { requests[method] = nil }
        let token = try await request.value
        tokens[method] = token
        return token
    }

    func discard(_ token: ServiceToken, for method: NotificationMethod) {
        // Another call may have replaced it already.
        if tokens[method] == token { tokens[method] = nil }
    }

    // MARK: - Requests

    private func requestToken(for method: NotificationMethod) async throws -> ServiceToken {
        let client = try await pdsClient()
        let current = try await validSession()
        do {
            do {
                return try await client.serviceToken(for: method, authorizer: DPoPAuthorizer(current, nonces: nonces))
            } catch TangledError.unauthorized {
                // The access token ended early, or this Mac's clock is off.
                let renewed = try await refresh(replacing: current)
                return try await client.serviceToken(for: method, authorizer: DPoPAuthorizer(renewed, nonces: nonces))
            }
        } catch TangledError.unauthorized {
            // Its message is about app passwords.
            throw TangledError.oauth(.invalidGrant)
        } catch TangledError.unexpectedStatus(let metadata, let message) {
            // The account may have moved to another server; look it up again next time.
            if (400..<500).contains(metadata.statusCode) { self.client = nil }
            throw TangledError.unexpectedStatus(metadata, message: message)
        }
    }

    private func pdsClient() async throws -> PDSClient {
        if let client { return client }
        let identity = try await IdentityResolver(session: session).identity(forDID: did)
        let client = PDSClient(baseURL: identity.pdsURL, session: session)
        self.client = client
        return client
    }

    // MARK: - Sessions

    /// The session to use now. Read each time, so a new sign-in is picked up.
    private func currentSession() throws -> OAuthSession {
        guard let stored = try storedSession() else { throw CredentialError.missingSession }
        if let unsaved, unsaved.old == stored {
            // Try again; the Keychain may have been unavailable only briefly.
            if save(unsaved.new) { self.unsaved = nil }
            return unsaved.new
        }
        unsaved = nil
        return stored
    }

    private func storedSession() throws -> OAuthSession? {
        guard let stored = try credentials.token(for: accountID) else { return nil }
        // A newer version's format might not decode; signing in again replaces it.
        return try? OAuthSession(storageString: stored)
    }

    private func validSession() async throws -> OAuthSession {
        if let refreshing { return try await refreshing.value }
        let current = try currentSession()
        if let expiresAt = current.expiresAt, expiresAt.timeIntervalSince(now()) <= 60 {
            return try await refresh(replacing: current)
        }
        return current
    }

    /// Returns a session newer than `expired`, refreshing it unless another caller did.
    private func refresh(replacing expired: OAuthSession) async throws -> OAuthSession {
        if let refreshing { return try await refreshing.value }
        let current = try currentSession()
        guard current == expired else { return current }

        // Its own task, so a caller being cancelled can't lose the new refresh token.
        let task = Task {
            // Cleared here rather than by the caller, so it's never cleared for a later refresh.
            defer { refreshing = nil }
            return try await renew(current)
        }
        refreshing = task
        return try await task.value
    }

    private func renew(_ old: OAuthSession) async throws -> OAuthSession {
        // What's stored for as long as nobody signs in again.
        let stored = try storedSession()
        do {
            let new = try await OSSignposter.auth.withInterval("Refresh session", account: accountID, outcome: { _ in "Session refreshed" }) {
                try await flow.refresh(old)
            }
            guard let stored, try storedSession() == stored else {
                // Signed in again or removed meanwhile, so end the one nobody will use.
                try? await flow.revoke(new)
                return try currentSession()
            }
            if !save(new) { unsaved = (stored, new) }
            Logger.Network.auth.notice("Refreshed session for account \(self.accountID, privacy: .public)")
            return new
        } catch TangledError.oauth(.invalidGrant) {
            Logger.Network.auth.error("Session ended for account \(self.accountID, privacy: .public)")
            // Never send its refresh token again, unless the user already signed in again.
            if let stored, try storedSession() == stored { try? credentials.removeToken(for: accountID) }
            unsaved = nil
            throw TangledError.oauth(.invalidGrant)
        }
    }

    /// Stores `new`, and returns whether that worked.
    private func save(_ new: OAuthSession) -> Bool {
        do {
            try credentials.setToken(new.storageString(), for: accountID)
            return true
        } catch {
            Logger.Network.auth.error("Couldn't save session for account \(self.accountID, privacy: .public): \(error.logDescription, privacy: .public)")
            return false
        }
    }
}

extension OAuthSession {
    /// The session as stored in the Keychain.
    nonisolated func storageString() throws -> String {
        String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
    }

    /// Reads a stored session.
    nonisolated init(storageString: String) throws {
        self = try JSONDecoder().decode(OAuthSession.self, from: Data(storageString.utf8))
    }
}
