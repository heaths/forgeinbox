import Foundation
import GitHubKit
import Observation

/// Signs in to GitHub.com or GitHub Enterprise Server and saves the account.
@Observable
final class AddGitHubAccountModel {
    enum Host: Hashable {
        case dotcom
        case enterprise
    }

    enum Method: Hashable {
        /// The OAuth device flow: the user enters a code on GitHub.
        case browser
        /// A classic personal access token with the `notifications` scope.
        case personalAccessToken
    }

    enum Phase: Equatable {
        case editing
        case requestingCode
        case waitingForAuthorization(DeviceCode)
        case verifying
        case finished(Account)
    }

    /// The server to sign in to; changing it resets ``method`` to that host's default.
    var host: Host = .dotcom {
        didSet { method = defaultMethod }
    }
    var enterpriseHost = ""
    var method: Method
    var personalAccessToken = ""

    /// The client ID of the user's own OAuth app, which overrides the app's built-in one.
    ///
    /// Required for browser sign-in on Enterprise Server, where the built-in app doesn't exist.
    var customClientID = ""

    private(set) var phase: Phase = .editing
    private(set) var errorMessage: String?

    /// Whether browser sign-in can start, which needs an OAuth app registered on the chosen host.
    var isBrowserSignInAvailable: Bool { oauthClientID != nil }

    /// Whether the app's own OAuth app serves the chosen host, so a custom client ID is optional.
    ///
    /// The built-in app is registered on github.com only.
    var hasBuiltInClientID: Bool { host == .dotcom && !builtInClientID.isEmpty }

    /// The client ID browser sign-in uses: the user's own, else the built-in one for github.com.
    var oauthClientID: String? {
        if let existing { return existing.oauthClientID }
        let custom = customClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return custom }
        return hasBuiltInClientID ? builtInClientID : nil
    }

    @ObservationIgnored private let accounts: AccountStore
    @ObservationIgnored private let builtInClientID: String
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var task: Task<Void, Never>?

    /// The account being signed in to again, or `nil` when adding one.
    @ObservationIgnored let existing: Account?

    /// - Parameters:
    ///   - clientID: The built-in github.com OAuth app's client ID, or empty if there is none.
    ///   - session: The session sign-in uses; tests pass a stubbed one.
    init(accounts: AccountStore, clientID: String = AppConfiguration.gitHubClientID, session: URLSession = NetworkSessions.api) {
        self.accounts = accounts
        self.builtInClientID = clientID
        self.session = session
        existing = nil
        // Starts on GitHub.com, the only host with a built-in OAuth app.
        method = clientID.isEmpty ? .personalAccessToken : .browser
    }

    /// Signs in to `account` again, or replaces its personal access token.
    ///
    /// Its server and sign-in method stay as they are; browser sign-in uses the OAuth app that
    /// issued its last token.
    init(reauthenticating account: Account, accounts: AccountStore, session: URLSession = NetworkSessions.api) {
        self.accounts = accounts
        builtInClientID = ""
        self.session = session
        existing = account
        method = account.oauthClientID == nil ? .personalAccessToken : .browser
    }

    /// Browser sign-in when the built-in app serves the host, otherwise a personal access token.
    private var defaultMethod: Method {
        hasBuiltInClientID ? .browser : .personalAccessToken
    }

    /// The API root for the chosen host, or `nil` if the Enterprise host isn't valid yet.
    var apiBaseURL: URL? {
        if let existing { return existing.baseURL }
        return switch host {
        case .dotcom: GitHubClient.defaultBaseURL
        case .enterprise: Self.enterpriseAPIURL(from: enterpriseHost)
        }
    }

    /// Where to create a classic token with the `notifications` scope already checked.
    var newTokenURL: URL? {
        guard let apiBaseURL else { return nil }
        var components = URLComponents(url: GitHubClient.webURL(forAPIBaseURL: apiBaseURL), resolvingAgainstBaseURL: false)
        components?.path = "/settings/tokens/new"
        components?.queryItems = [
            URLQueryItem(name: "scopes", value: "notifications"),
            URLQueryItem(name: "description", value: "Forge Inbox"),
        ]
        return components?.url
    }

    var canSubmit: Bool {
        guard phase == .editing, apiBaseURL != nil else { return false }
        return switch method {
        case .browser: isBrowserSignInAvailable && apiBaseURL != nil
        case .personalAccessToken: !personalAccessToken.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// Starts sign-in with the chosen method.
    func submit() {
        guard canSubmit, let apiBaseURL else { return }
        errorMessage = nil
        let clientID = method == .browser ? oauthClientID : nil
        task = Task {
            do {
                let token = if let clientID {
                    try await signInWithBrowser(apiBaseURL: apiBaseURL, clientID: clientID)
                } else {
                    AccessToken(personalAccessToken.trimmingCharacters(in: .whitespaces))
                }
                try await save(token, apiBaseURL: apiBaseURL, clientID: clientID)
            } catch is CancellationError {
                phase = .editing
            } catch {
                errorMessage = error.localizedDescription
                phase = .editing
            }
        }
    }

    /// Stops waiting for authorization.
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

    private func signInWithBrowser(apiBaseURL: URL, clientID: String) async throws -> AccessToken {
        let flow = DeviceFlow(
            clientID: clientID,
            webURL: GitHubClient.webURL(forAPIBaseURL: apiBaseURL),
            session: session
        )
        phase = .requestingCode
        let code = try await flow.requestCode()
        phase = .waitingForAuthorization(code)
        return try await flow.waitForToken(code)
    }

    /// Looks up who the token belongs to, then saves the account and token.
    ///
    /// - Parameter clientID: The OAuth app that issued the token, kept so it can be refreshed.
    private func save(_ token: AccessToken, apiBaseURL: URL, clientID: String?) async throws {
        phase = .verifying
        let user = try await GitHubClient(baseURL: apiBaseURL, session: session).authenticatedUser(token: token)
        try Task.checkCancellation()
        if let existing, existing.userID != String(user.id) {
            throw AccountMismatchError(expected: existing.login, actual: user.login, isPersonalAccessToken: clientID == nil)
        }
        let account = Account(kind: .github, baseURL: apiBaseURL, login: user.login, userID: String(user.id), oauthClientID: clientID)
        phase = .finished(try accounts.add(account, token: StoredToken(token).storageString))
    }

    /// Turns "ghe.example.com" or "https://ghe.example.com/" into "https://ghe.example.com/api/v3".
    static func enterpriseAPIURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard var components = URLComponents(string: withScheme),
              let host = components.host, !host.isEmpty,
              components.scheme == "https" || components.scheme == "http"
        else { return nil }
        components.path = "/api/v3"
        components.query = nil
        components.fragment = nil
        return components.url
    }
}
