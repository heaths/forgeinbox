import Foundation
import Observation
import os
import TangledKit

/// Signs in to Tangled with an ATProto handle, and saves the account.
///
/// Any ATProto account works, including Bluesky ones. Browser sign-in only allows Tangled's
/// notification methods, but its session stays on this Mac and lasts at most two weeks. An app
/// password allows more, syncs and doesn't expire; it only goes to the server that hosts the
/// account, never to Tangled.
@Observable
final class AddTangledAccountModel {
    enum Method: Hashable {
        /// OAuth in the user's browser.
        case browser
        case appPassword
    }

    enum Phase: Equatable {
        case editing
        case waitingForBrowser
        case verifying
        case finished(Account)
    }

    /// The handle as typed. Unused when signing in again, which goes by the account's DID.
    var handle = ""
    var method: Method
    var appPassword = ""

    private(set) var phase: Phase = .editing
    private(set) var errorMessage: String?

    /// The account being signed in to again, or `nil` when adding one.
    @ObservationIgnored let existing: Account?

    @ObservationIgnored private let accounts: AccountStore
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let authenticate: @MainActor (_ url: URL, _ callbackScheme: String) async throws -> URL
    @ObservationIgnored private var task: Task<Void, Never>?

    /// - Parameters:
    ///   - account: The account to sign in to again the same way, or `nil` to add one.
    ///   - session: The session sign-in uses; tests pass a stubbed one.
    ///   - authenticate: Opens the authorization page and returns the redirect; tests pass a fake.
    init(
        reauthenticating account: Account? = nil,
        accounts: AccountStore,
        session: URLSession = NetworkSessions.api,
        authenticate: @escaping @MainActor (_ url: URL, _ callbackScheme: String) async throws -> URL = {
            try await WebAuthenticator.authenticate(url: $0, callbackScheme: $1)
        }
    ) {
        existing = account
        method = account.map { $0.oauthClientID == nil ? .appPassword : .browser } ?? .browser
        self.authenticate = authenticate
        self.accounts = accounts
        self.session = session
    }

    var canSubmit: Bool {
        phase == .editing && (method == .browser || !trimmedPassword.isEmpty)
            && (existing != nil || !handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var trimmedPassword: String {
        appPassword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Starts sign-in with the chosen method.
    func submit() {
        guard canSubmit else { return }
        errorMessage = nil

        // Checked before any request, so a password pasted into the handle field stays here.
        let parsed = Handle(handle)
        guard existing != nil || parsed != nil else {
            errorMessage = String(localized: "Enter your full handle, including the domain.")
            return
        }

        let password = method == .appPassword ? trimmedPassword : nil
        let methodName = password == nil ? "browser" : "app password"
        if let existing {
            Logger.UI.auth.info("Signing in again to account \(existing.id, privacy: .public) with \(methodName, privacy: .public)")
        } else {
            Logger.UI.auth.info("Adding tangled account with \(methodName, privacy: .public)")
        }
        phase = .verifying
        task = Task {
            do {
                try await OSSignposter.auth.withInterval("Sign in", account: existing?.id, outcome: { "Authentication complete" }) {
                    try await signIn(handle: parsed, password: password)
                }
            } catch {
                // cancel() already returned to editing, and another sign-in may have started since.
                guard !Task.isCancelled else {
                    Logger.UI.auth.info("Sign-in cancelled")
                    return
                }
                if error is CancellationError {
                    // The user closed the browser page.
                    Logger.UI.auth.info("Sign-in cancelled in the browser")
                    phase = .editing
                    return
                }
                Logger.Network.auth.error("Sign-in failed: \(error.logDescription, privacy: .public) \(error.localizedDescription, privacy: .private)")
                errorMessage = error.localizedDescription
                phase = .editing
            }
        }
    }

    /// Stops sign-in.
    func cancel() {
        task?.cancel()
        task = nil
        phase = .editing
    }

    /// Waits for a submitted sign-in to finish, so tests needn't poll ``phase``.
    func waitForSubmission() async {
        await task?.value
    }

    // MARK: - Steps

    /// - Parameter password: The app password, or `nil` to use the browser.
    private func signIn(handle: Handle?, password: String?) async throws {
        let resolver = IdentityResolver(session: session)
        let identity: Identity
        if let did = existing?.userID {
            identity = try await resolver.identity(forDID: did)
        } else if let handle {
            identity = try await resolver.identity(for: handle)
        } else {
            throw TangledError.accountNotFound
        }

        var account = Account(kind: .tangled, baseURL: TangledClient.webURL,
                              login: identity.handle?.value ?? existing?.login ?? identity.did, userID: identity.did)
        let saved: Account
        if let password {
            try await OSSignposter.auth.withInterval("Verify token", account: existing?.id, outcome: { "Token verified" }) {
                try await verify(password, for: identity)
            }
            try Task.checkCancellation()
            saved = try accounts.add(account, token: StoredToken(accessToken: password).storageString)
        } else {
            // Signing in again keeps the client ID, like other forges.
            let clientID = existing?.oauthClientID ?? AppConfiguration.tangledClientID
            account.oauthClientID = clientID
            saved = try await signInWithBrowser(identity: identity, account: account, clientID: clientID)
        }
        Logger.Network.auth.notice("Authentication complete for account \(saved.id, privacy: .public)")
        phase = .finished(saved)
    }

    /// Has the user approve the app in the browser, checks the session and saves the account.
    private func signInWithBrowser(identity: Identity, account: Account, clientID: String) async throws -> Account {
        let redirectURI = AppConfiguration.tangledRedirectURI
        let nonces = DPoPNonces()
        let flow = AuthorizationCodeFlow(clientID: clientID, redirectURI: redirectURI, session: session, nonces: nonces)
        let authorization = try await flow.makeAuthorization(for: identity)
        try Task.checkCancellation()

        phase = .waitingForBrowser
        let callback = try await OSSignposter.auth.withInterval("Wait for authorization", account: existing?.id, outcome: { _ in "Authorized" }) {
            try await authenticate(authorization.url, redirectURI.scheme ?? "")
        }
        try Task.checkCancellation()

        phase = .verifying
        let oauthSession = try await OSSignposter.auth.withInterval("Exchange code", account: existing?.id, outcome: { _ in "Received token" }) {
            try await flow.exchange(callbackURL: callback, authorization: authorization)
        }
        do {
            try await OSSignposter.auth.withInterval("Verify token", account: existing?.id, outcome: { "Token verified" }) {
                let client = PDSClient(baseURL: identity.pdsURL, session: session)
                for method in NotificationMethod.allCases {
                    _ = try await client.serviceToken(for: method, authorizer: DPoPAuthorizer(oauthSession, nonces: nonces))
                }
            }
            try Task.checkCancellation()
            return try accounts.add(account, token: oauthSession.storageString(), onThisDeviceOnly: true)
        } catch {
            // Its own task, so the session is ended even if the user cancelled.
            await Task { try? await flow.revoke(oauthSession) }.value
            throw error
        }
    }

    /// Signs in, checks that the server issues tokens for Tangled, and ends the session. The
    /// adapter starts its own.
    private func verify(_ password: String, for identity: Identity) async throws {
        let client = PDSClient(baseURL: identity.pdsURL, session: session)
        let session = try await client.createSession(did: identity.did, appPassword: password)
        let result: Result<Void, any Error>
        do {
            _ = try await client.serviceToken(for: .listNotifications, authorizer: BearerAuthorizer(session))
            result = .success(())
        } catch {
            result = .failure(error)
        }
        // Its own task, so the session is ended even if the user cancelled.
        await Task { try? await client.deleteSession(session) }.value
        try result.get()
    }
}
