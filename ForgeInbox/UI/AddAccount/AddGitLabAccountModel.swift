import Foundation
import GitLabKit
import Observation

/// Signs in to GitLab.com or a self-managed GitLab instance and saves the account.
///
/// Browser sign-in uses the OAuth device flow (GitLab 17.9 and later by default) with the
/// app's built-in application on GitLab.com or the user's own. Its tokens expire after two
/// hours and are refreshed with the stored refresh token.
@Observable
final class AddGitLabAccountModel {
    enum Host: Hashable {
        case dotcom
        case selfManaged
    }

    enum Method: Hashable {
        /// The OAuth device flow: the user enters a code on GitLab.
        case browser
        /// A personal access token with the `api` scope.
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
    var server = ""
    var method: Method
    var personalAccessToken = ""

    /// The application ID of the user's own OAuth application, which overrides the built-in one.
    ///
    /// Required for browser sign-in on self-managed instances.
    var customClientID = ""

    private(set) var phase: Phase = .editing
    private(set) var errorMessage: String?

    /// Whether browser sign-in can start, which needs an OAuth application on the chosen host.
    var isBrowserSignInAvailable: Bool { oauthClientID != nil }

    /// Whether the app's own OAuth application serves the chosen host, so a custom ID is optional.
    var hasBuiltInClientID: Bool { host == .dotcom && !builtInClientID.isEmpty }

    /// The application ID browser sign-in uses: the user's own, else the built-in one for GitLab.com.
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
    ///   - clientID: The built-in GitLab.com application ID, or empty if there is none.
    ///   - session: The session sign-in uses; tests pass a stubbed one.
    init(accounts: AccountStore, clientID: String = AppConfiguration.gitLabClientID, session: URLSession = NetworkSessions.api) {
        self.accounts = accounts
        self.builtInClientID = clientID
        self.session = session
        existing = nil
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

    /// Browser sign-in when the built-in application serves the host, otherwise a token.
    private var defaultMethod: Method {
        hasBuiltInClientID ? .browser : .personalAccessToken
    }

    /// The API root for the chosen host, or `nil` if the self-managed server isn't valid yet.
    var apiBaseURL: URL? {
        if let existing { return existing.baseURL }
        return switch host {
        case .dotcom: GitLabClient.defaultBaseURL
        case .selfManaged: Self.apiURL(from: server)
        }
    }

    /// Where to create a personal access token, with its name and the `api` scope filled in.
    var newTokenURL: URL? {
        guard let apiBaseURL else { return nil }
        let webURL = GitLabClient.webURL(forAPIBaseURL: apiBaseURL)
        var components = URLComponents(url: webURL.appending(path: "-/user_settings/personal_access_tokens"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "name", value: "Forge Inbox"),
            URLQueryItem(name: "scopes", value: "api"),
        ]
        return components?.url
    }

    var canSubmit: Bool {
        guard phase == .editing, apiBaseURL != nil else { return false }
        return switch method {
        case .browser: isBrowserSignInAvailable
        case .personalAccessToken: !trimmedToken.isEmpty
        }
    }

    private var trimmedToken: String {
        personalAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Starts sign-in with the chosen method.
    func submit() {
        guard canSubmit, let apiBaseURL else { return }
        errorMessage = nil
        let clientID = method == .browser ? oauthClientID : nil
        let pastedToken = trimmedToken
        task = Task {
            do {
                let token = if let clientID {
                    try await signInWithBrowser(apiBaseURL: apiBaseURL, clientID: clientID)
                } else {
                    AccessToken(pastedToken)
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

    private func signInWithBrowser(apiBaseURL: URL, clientID: String) async throws -> AccessToken {
        let flow = DeviceFlow(clientID: clientID, webURL: GitLabClient.webURL(forAPIBaseURL: apiBaseURL), session: session)
        phase = .requestingCode
        let code = try await flow.requestCode()
        phase = .waitingForAuthorization(code)
        return try await flow.waitForToken(code)
    }

    /// Looks up who the token belongs to, then saves the account and token.
    ///
    /// - Parameter clientID: The OAuth application that issued the token, kept so it can be refreshed.
    private func save(_ token: AccessToken, apiBaseURL: URL, clientID: String?) async throws {
        phase = .verifying
        let user = try await GitLabClient(baseURL: apiBaseURL, session: session).currentUser(token: token)
        try Task.checkCancellation()
        if let existing, existing.userID != String(user.id) {
            throw AccountMismatchError(expected: existing.login, actual: user.username, isPersonalAccessToken: clientID == nil)
        }
        let account = Account(kind: .gitlab, baseURL: apiBaseURL, login: user.username, userID: String(user.id), oauthClientID: clientID)
        phase = .finished(try accounts.add(account, token: StoredToken(token).storageString))
    }

    /// Turns "gitlab.example.com" or "https://gitlab.example.com/gitlab/" into
    /// "https://gitlab.example.com/gitlab/api/v4", keeping any path the instance is served under.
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
        if path.hasSuffix("/api/v4") { path.removeLast("/api/v4".count) }
        components.path = path + "/api/v4"
        components.query = nil
        components.fragment = nil
        return components.url
    }
}
