import Foundation
import os
import TangledKit

/// Hands out tokens for Tangled's notification service, however the account signed in.
///
/// ``TangledAdapter`` only knows this protocol, so it doesn't care about passwords or sessions.
// TODO(Tangled OAuth): Add a conforming type that holds an OAuth session. That session is bound to
// a key on this device, so it must not go in the synced Keychain item, and it lasts at most two
// weeks for a public client: report that sign-in is required when it ends.
nonisolated protocol ServiceTokenProviding: Sendable {
    /// Returns a token for `method`, reusing one that hasn't expired.
    func token(for method: NotificationMethod) async throws -> ServiceToken

    /// Drops a token the service rejected, so the next call gets a new one.
    func discard(_ token: ServiceToken, for method: NotificationMethod) async
}

/// Gets service tokens by signing in to the user's server (PDS) with an app password.
///
/// The app password syncs between Macs in the Keychain. The session it starts stays in this
/// Mac's memory, since its refresh token is single use.
actor AppPasswordServiceTokens: ServiceTokenProviding {
    private struct SignedIn {
        let client: PDSClient
        let session: Session
    }

    private let accountID: UUID
    private let did: String
    private let session: URLSession
    private let password: @Sendable () async throws -> String
    private let now: @Sendable () -> Date

    private var current: SignedIn?
    private var tokens: [NotificationMethod: ServiceToken] = [:]

    // Work in progress, which concurrent callers wait on instead of starting their own.
    private var signingIn: Task<SignedIn, any Error>?
    private var requests: [NotificationMethod: Task<ServiceToken, any Error>] = [:]

    /// A password the server refused and why. It isn't sent again until the stored one changes,
    /// since servers lock out accounts after too many failed sign-ins.
    private var refused: (password: String, error: TangledError)?

    /// Creates a provider.
    ///
    /// - Parameters:
    ///   - did: The account's DID, which finds its server.
    ///   - password: Returns the stored app password. Called for each sign-in, so a password
    ///     changed on another Mac is used once it syncs.
    ///   - now: The clock, which tests replace.
    init(accountID: UUID, did: String, session: URLSession, now: @escaping @Sendable () -> Date = { .now },
         password: @escaping @Sendable () async throws -> String) {
        self.accountID = accountID
        self.did = did
        self.session = session
        self.now = now
        self.password = password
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

    // MARK: - Sessions

    private func requestToken(for method: NotificationMethod) async throws -> ServiceToken {
        let signedIn = try await signIn(replacing: nil)
        do {
            return try await signedIn.client.serviceToken(for: method, authorizer: BearerAuthorizer(signedIn.session))
        } catch TangledError.unauthorized {
            // Access tokens only last a couple of hours, so this is routine.
            let renewed = try await signIn(replacing: signedIn.session)
            return try await renewed.client.serviceToken(for: method, authorizer: BearerAuthorizer(renewed.session))
        } catch TangledError.unexpectedStatus(let metadata, let message) {
            // The account may have moved to another server; look it up again next time.
            if (400..<500).contains(metadata.statusCode) { current = nil }
            throw TangledError.unexpectedStatus(metadata, message: message)
        }
    }

    /// Returns the current session, or a new one if there's none or it's the `expired` one.
    private func signIn(replacing expired: Session?) async throws -> SignedIn {
        if let signingIn { return try await signingIn.value }
        if let current, current.session != expired { return current }

        let old = current
        let task = Task { try await renew(old) }
        signingIn = task
        defer { signingIn = nil }
        do {
            let signedIn = try await task.value
            current = signedIn
            return signedIn
        } catch TangledError.unauthorized(let metadata) {
            current = nil
            throw TangledError.unauthorized(metadata)
        }
    }

    /// Refreshes `old`, or signs in with the app password if there's none or it can't be refreshed.
    private func renew(_ old: SignedIn?) async throws -> SignedIn {
        if let old {
            do {
                return SignedIn(client: old.client, session: try await old.client.refreshSession(old.session))
            } catch TangledError.unauthorized {
                Logger.Network.auth.notice("Session ended for account \(self.accountID, privacy: .public); signing in again")
            }
        }

        let password = try await password()
        if let refused, refused.password == password { throw refused.error }

        return try await OSSignposter.auth.withInterval("Start session", account: accountID, outcome: { _ in "Session started" }) {
            let identity = try await IdentityResolver(session: session).identity(forDID: did)
            let client = PDSClient(baseURL: identity.pdsURL, session: session)
            do {
                let started = try await client.createSession(did: did, appPassword: password)
                Logger.Network.auth.notice("Started session for account \(self.accountID, privacy: .public)")
                return SignedIn(client: client, session: started)
            } catch let error as TangledError where error.requiresSignIn {
                Logger.Network.auth.error("App password refused for account \(self.accountID, privacy: .public)")
                refused = (password, error)
                throw error
            }
        }
    }
}
