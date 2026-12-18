import Foundation
import GiteaKit
import Observation
import os

/// Signs in to Gitea, Forgejo or Codeberg and saves the account.
///
/// The three share one API. Browser sign-in uses the OAuth authorization code flow with PKCE
/// and a loopback redirect, since neither server has a device flow. It needs a public OAuth
/// application: the app's built-in one on gitea.com or Codeberg when configured, or the user's
/// own. Its tokens expire after an hour and are refreshed with the stored refresh token.
@Observable
final class AddGiteaAccountModel {
    enum Host: Hashable {
        /// gitea.com for Gitea; Codeberg is always hosted and Forgejo never is.
        case hosted
        case selfHosted
    }

    enum Method: Hashable {
        /// The OAuth authorization code flow in the user's browser.
        case browser
        /// An access token with notification and user scopes.
        case accessToken
    }

    enum Phase: Equatable {
        case editing
        case waitingForBrowser(URL)
        case verifying
        case finished(Account)
    }

    /// Gitea, Forgejo or Codeberg; changing it resets ``host`` and ``method``.
    var service: ForgeKind = .gitea {
        didSet {
            host = service == .forgejo ? .selfHosted : .hosted
            method = defaultMethod
        }
    }

    /// The server to sign in to; changing it resets ``method`` to that host's default.
    var host: Host = .hosted {
        didSet { method = defaultMethod }
    }
    var server = ""
    var method: Method
    var accessToken = ""

    /// The client ID of the user's own OAuth application, which overrides the built-in one.
    var customClientID = ""

    private(set) var phase: Phase = .editing
    private(set) var errorMessage: String?

    /// Whether browser sign-in can start, which needs an OAuth application on the chosen host.
    var isBrowserSignInAvailable: Bool { oauthClientID != nil }

    /// Whether the app's own OAuth application serves the chosen host, so a custom ID is optional.
    var hasBuiltInClientID: Bool { isHosted && !(builtInClientIDs[service] ?? "").isEmpty }

    /// The client ID browser sign-in uses: the user's own, else the built-in one for the host.
    var oauthClientID: String? {
        if let existing { return existing.oauthClientID }
        let custom = customClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return custom }
        return hasBuiltInClientID ? builtInClientIDs[service] : nil
    }

    /// Whether the chosen service and host is a public instance with a fixed address.
    var isHosted: Bool {
        switch service {
        case .codeberg: true
        case .gitea: host == .hosted
        default: false
        }
    }

    @ObservationIgnored private let accounts: AccountStore
    @ObservationIgnored private let builtInClientIDs: [ForgeKind: String]
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let makeReceiver: @Sendable () -> any AuthorizationRedirectReceiving
    @ObservationIgnored private let openURL: @MainActor (URL) -> Void
    @ObservationIgnored private var task: Task<Void, Never>?

    /// The account being signed in to again, or `nil` when adding one.
    @ObservationIgnored let existing: Account?

    /// - Parameters:
    ///   - clientIDs: Built-in client IDs for gitea.com (`.gitea`) and Codeberg; empty for none.
    ///   - session: The session sign-in uses; tests pass a stubbed one.
    ///   - makeReceiver: Makes the listener for the browser's redirect; tests pass a fake.
    ///   - openURL: Opens the authorization page; tests capture it instead.
    init(
        accounts: AccountStore,
        clientIDs: [ForgeKind: String] = [.gitea: AppConfiguration.giteaComClientID, .codeberg: AppConfiguration.codebergClientID],
        session: URLSession = NetworkSessions.api,
        makeReceiver: @escaping @Sendable () -> any AuthorizationRedirectReceiving = { LoopbackRedirectReceiver() },
        openURL: @escaping @MainActor (URL) -> Void = { ExternalBrowser.open($0) }
    ) {
        self.accounts = accounts
        builtInClientIDs = clientIDs
        self.session = session
        self.makeReceiver = makeReceiver
        self.openURL = openURL
        existing = nil
        method = (clientIDs[.gitea] ?? "").isEmpty ? .accessToken : .browser
    }

    /// Signs in to `account` again, or replaces its access token.
    ///
    /// Its server and sign-in method stay as they are; browser sign-in uses the OAuth app that
    /// issued its last token.
    init(
        reauthenticating account: Account,
        accounts: AccountStore,
        session: URLSession = NetworkSessions.api,
        makeReceiver: @escaping @Sendable () -> any AuthorizationRedirectReceiving = { LoopbackRedirectReceiver() },
        openURL: @escaping @MainActor (URL) -> Void = { ExternalBrowser.open($0) }
    ) {
        self.accounts = accounts
        builtInClientIDs = [:]
        self.session = session
        self.makeReceiver = makeReceiver
        self.openURL = openURL
        existing = account
        service = account.kind
        method = account.oauthClientID == nil ? .accessToken : .browser
    }

    /// Browser sign-in when the built-in application serves the host, otherwise a token.
    private var defaultMethod: Method {
        hasBuiltInClientID ? .browser : .accessToken
    }

    /// The API root for the chosen host, or `nil` if the self-hosted server isn't valid yet.
    var apiBaseURL: URL? {
        if let existing { return existing.baseURL }
        return switch service {
        case .codeberg: GiteaClient.codebergBaseURL
        case .gitea where host == .hosted: GiteaClient.giteaComBaseURL
        default: Self.apiURL(from: server)
        }
    }

    /// The settings page where users create access tokens and OAuth applications.
    var newTokenURL: URL? {
        apiBaseURL.map { GiteaClient.webURL(forAPIBaseURL: $0).appending(path: "user/settings/applications") }
    }

    var canSubmit: Bool {
        guard phase == .editing, apiBaseURL != nil else { return false }
        return switch method {
        case .browser: isBrowserSignInAvailable
        case .accessToken: !trimmedToken.isEmpty
        }
    }

    private var trimmedToken: String {
        accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Starts sign-in with the chosen method.
    func submit() {
        guard canSubmit, let apiBaseURL else { return }
        errorMessage = nil
        let clientID = method == .browser ? oauthClientID : nil
        logSubmission(usesBuiltInClientID: clientID != nil && clientID == builtInClientIDs[service])
        let pastedToken = trimmedToken
        task = Task {
            do {
                try await OSSignposter.auth.withInterval("Sign in", account: existing?.id, outcome: { "Authentication complete" }) {
                    let token = if let clientID {
                        try await signInWithBrowser(apiBaseURL: apiBaseURL, clientID: clientID)
                    } else {
                        AccessToken(pastedToken)
                    }
                    try await save(token, apiBaseURL: apiBaseURL, clientID: clientID)
                }
            } catch is CancellationError {
                Logger.UI.auth.info("Sign-in cancelled")
                phase = .editing
            } catch {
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

    /// Logs how sign-in starts, without the host, token or client ID.
    private func logSubmission(usesBuiltInClientID: Bool) {
        let method = switch method {
        case .browser: usesBuiltInClientID ? "browser" : "browser with custom client ID"
        case .accessToken: "access token"
        }
        if let existing {
            Logger.UI.auth.info("Signing in again to account \(existing.id, privacy: .public) with \(method, privacy: .public)")
        } else {
            Logger.UI.auth.info("Adding \(self.isHosted ? "hosted" : "self-hosted", privacy: .public) \(self.service.rawValue, privacy: .public) account with \(method, privacy: .public)")
        }
    }

    private func signInWithBrowser(apiBaseURL: URL, clientID: String) async throws -> AccessToken {
        let receiver = makeReceiver()
        defer { receiver.stop() }
        let redirectURI = try await receiver.start()

        let flow = AuthorizationCodeFlow(clientID: clientID, webURL: GiteaClient.webURL(forAPIBaseURL: apiBaseURL), session: session)
        let authorization = flow.makeAuthorization(redirectURI: redirectURI)
        phase = .waitingForBrowser(authorization.url)
        openURL(authorization.url)

        let callback = try await OSSignposter.auth.withInterval("Wait for authorization", account: existing?.id, outcome: { _ in "Authorized" }) {
            try await receiver.waitForRedirect()
        }
        phase = .verifying
        return try await OSSignposter.auth.withInterval("Exchange code", account: existing?.id, outcome: { _ in "Received token" }) {
            try await flow.exchange(callbackURL: callback, authorization: authorization)
        }
    }

    /// Looks up who the token belongs to and which server it's on, then saves the account and token.
    ///
    /// - Parameter clientID: The OAuth application that issued the token, kept so it can be refreshed.
    private func save(_ token: AccessToken, apiBaseURL: URL, clientID: String?) async throws {
        phase = .verifying
        let client = GiteaClient(baseURL: apiBaseURL, session: session)
        let user = try await OSSignposter.auth.withInterval("Verify token", account: existing?.id, outcome: { _ in "Token verified" }) {
            try await client.currentUser(token: token)
        }
        try Task.checkCancellation()
        if let existing, existing.userID != String(user.id) {
            throw AccountMismatchError(expected: existing.login, actual: user.login, isPersonalAccessToken: clientID == nil)
        }
        let kind = try await resolvedKind(client: client, token: token)
        let account = Account(kind: kind, baseURL: apiBaseURL, login: user.login, userID: String(user.id), oauthClientID: clientID)
        let saved = try accounts.add(account, token: StoredToken(token).storageString)
        Logger.Network.auth.notice("Authentication complete for account \(saved.id, privacy: .public)")
        phase = .finished(saved)
    }

    /// The service to record: a self-hosted server says whether it runs Gitea or Forgejo, so
    /// picking the wrong one doesn't matter. Codeberg and gitea.com are known.
    private func resolvedKind(client: GiteaClient, token: AccessToken) async throws -> ForgeKind {
        if let existing { return existing.kind }
        guard !isHosted else { return service }
        do {
            return switch try await client.flavor(token: token) {
            case .forgejo: .forgejo
            case .gitea: .gitea
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Logger.Network.auth.error("Couldn't detect server flavor: \(error.logDescription, privacy: .public)")
            return service
        }
    }

    /// Turns "git.example.com" or "https://example.com/git/" into
    /// "https://example.com/git/api/v1", keeping any path the instance is served under.
    static func apiURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard var components = URLComponents(string: withScheme),
              let host = components.host, !host.isEmpty,
              components.scheme == "https" || components.scheme == "http"
        else { return nil }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        // Accept a pasted API URL too.
        if path.hasSuffix("/api/v1") { path.removeLast("/api/v1".count) }
        components.path = path + "/api/v1"
        components.query = nil
        components.fragment = nil
        return components.url
    }
}
