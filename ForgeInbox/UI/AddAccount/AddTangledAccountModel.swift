import Foundation
import Observation
import os
import TangledKit

/// Signs in to Tangled with an ATProto handle and app password, and saves the account.
///
/// Any ATProto account works, including Bluesky ones. The password only goes to the server that
/// hosts the account, never to Tangled.
// TODO(Tangled OAuth): Add a browser method: pushed authorization request, PKCE and DPoP, with a
// custom URL scheme redirect, since the spec allows loopback only for development. It needs client
// metadata hosted at an HTTPS URL; that URL is the client ID to save in `Account.oauthClientID`,
// where `nil` means an app password.
@Observable
final class AddTangledAccountModel {
    enum Phase: Equatable {
        case editing
        case verifying
        case finished(Account)
    }

    /// The handle as typed. Unused when signing in again, which goes by the account's DID.
    var handle = ""
    var appPassword = ""

    private(set) var phase: Phase = .editing
    private(set) var errorMessage: String?

    /// The account being signed in to again, or `nil` when adding one.
    @ObservationIgnored let existing: Account?

    @ObservationIgnored private let accounts: AccountStore
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var task: Task<Void, Never>?

    /// - Parameters:
    ///   - account: The account whose app password to replace, or `nil` to add one.
    ///   - session: The session sign-in uses; tests pass a stubbed one.
    init(reauthenticating account: Account? = nil, accounts: AccountStore, session: URLSession = NetworkSessions.api) {
        existing = account
        self.accounts = accounts
        self.session = session
    }

    var canSubmit: Bool {
        phase == .editing && !trimmedPassword.isEmpty
            && (existing != nil || !handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var trimmedPassword: String {
        appPassword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Checks the handle and app password, then saves the account.
    func submit() {
        guard canSubmit else { return }
        errorMessage = nil

        // Checked before any request, so a password pasted into the handle field stays here.
        let parsed = Handle(handle)
        guard existing != nil || parsed != nil else {
            errorMessage = String(localized: "Enter your full handle, including the domain.")
            return
        }

        if let existing {
            Logger.UI.auth.info("Signing in again to account \(existing.id, privacy: .public) with app password")
        } else {
            Logger.UI.auth.info("Adding tangled account with app password")
        }
        let password = trimmedPassword
        phase = .verifying
        task = Task {
            do {
                try await OSSignposter.auth.withInterval("Sign in", account: existing?.id, outcome: { "Authentication complete" }) {
                    try await signIn(handle: parsed, password: password)
                }
            } catch is CancellationError {
                Logger.UI.auth.info("Sign-in cancelled")
                phase = .editing
            } catch {
                // cancel() already returned to editing; the interrupted request isn't worth showing.
                guard !Task.isCancelled else { return }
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

    private func signIn(handle: Handle?, password: String) async throws {
        let resolver = IdentityResolver(session: session)
        let identity: Identity
        if let did = existing?.userID {
            identity = try await resolver.identity(forDID: did)
        } else if let handle {
            identity = try await resolver.identity(for: handle)
        } else {
            throw TangledError.accountNotFound
        }

        try await OSSignposter.auth.withInterval("Verify token", account: existing?.id, outcome: { "Token verified" }) {
            try await verify(password, for: identity)
        }
        try Task.checkCancellation()

        let account = Account(kind: .tangled, baseURL: TangledClient.webURL,
                              login: identity.handle?.value ?? existing?.login ?? identity.did, userID: identity.did)
        let saved = try accounts.add(account, token: StoredToken(accessToken: password).storageString)
        Logger.Network.auth.notice("Authentication complete for account \(saved.id, privacy: .public)")
        phase = .finished(saved)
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
