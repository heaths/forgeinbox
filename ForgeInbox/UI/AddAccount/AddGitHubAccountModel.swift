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

    private(set) var phase: Phase = .editing
    private(set) var errorMessage: String?

    /// Whether browser sign-in is available, which needs an OAuth app registered on the chosen host.
    ///
    /// The OAuth app is registered on github.com only, so Enterprise Server needs a token.
    var isBrowserSignInAvailable: Bool { host == .dotcom && !clientID.isEmpty }

    @ObservationIgnored private let accounts: AccountStore
    @ObservationIgnored private let clientID: String
    @ObservationIgnored private var task: Task<Void, Never>?

    /// - Parameter clientID: The GitHub OAuth app's client ID, or empty to offer only tokens.
    init(accounts: AccountStore, clientID: String = AppConfiguration.gitHubClientID) {
        self.accounts = accounts
        self.clientID = clientID
        // Starts on GitHub.com, the only host with browser sign-in.
        method = clientID.isEmpty ? .personalAccessToken : .browser
    }

    /// Browser sign-in when it's available, otherwise a personal access token.
    private var defaultMethod: Method {
        isBrowserSignInAvailable ? .browser : .personalAccessToken
    }

    /// The API root for the chosen host, or `nil` if the Enterprise host isn't valid yet.
    var apiBaseURL: URL? {
        switch host {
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
        case .browser: isBrowserSignInAvailable
        case .personalAccessToken: !personalAccessToken.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// Starts sign-in with the chosen method.
    func submit() {
        guard canSubmit, let apiBaseURL else { return }
        errorMessage = nil
        task = Task {
            do {
                let token = switch method {
                case .browser: try await signInWithBrowser(apiBaseURL: apiBaseURL)
                case .personalAccessToken: AccessToken(personalAccessToken.trimmingCharacters(in: .whitespaces))
                }
                try await save(token, apiBaseURL: apiBaseURL)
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

    // MARK: - Steps

    private func signInWithBrowser(apiBaseURL: URL) async throws -> AccessToken {
        guard isBrowserSignInAvailable else { throw CancellationError() }
        let flow = DeviceFlow(
            clientID: clientID,
            webURL: GitHubClient.webURL(forAPIBaseURL: apiBaseURL),
            session: NetworkSessions.api
        )
        phase = .requestingCode
        let code = try await flow.requestCode()
        phase = .waitingForAuthorization(code)
        return try await flow.waitForToken(code)
    }

    /// Looks up who the token belongs to, then saves the account and token.
    private func save(_ token: AccessToken, apiBaseURL: URL) async throws {
        phase = .verifying
        let user = try await GitHubClient(baseURL: apiBaseURL, session: NetworkSessions.api).authenticatedUser(token: token)
        let account = Account(kind: .github, baseURL: apiBaseURL, login: user.login, userID: String(user.id))
        // Store the whole token as JSON so its expiry and refresh token are kept too.
        phase = .finished(try accounts.add(account, token: token.storageString))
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
