import Foundation
import GitLabKit
import Observation

/// Signs in to GitLab.com or a self-managed GitLab instance with a personal access token,
/// and saves the account.
///
/// Browser sign-in isn't offered yet: GitLab's OAuth tokens expire after two hours and need
/// refreshing, which the app doesn't do.
@Observable
final class AddGitLabAccountModel {
    enum Host: Hashable {
        case dotcom
        case selfManaged
    }

    enum Phase: Equatable {
        case editing
        case verifying
        case finished(Account)
    }

    var host: Host = .dotcom
    var server = ""
    var personalAccessToken = ""

    private(set) var phase: Phase = .editing
    private(set) var errorMessage: String?

    @ObservationIgnored private let accounts: AccountStore
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var task: Task<Void, Never>?

    /// - Parameter session: The session used to check the token; tests pass a stubbed one.
    init(accounts: AccountStore, session: URLSession = NetworkSessions.api) {
        self.accounts = accounts
        self.session = session
    }

    /// The API root for the chosen host, or `nil` if the self-managed server isn't valid yet.
    var apiBaseURL: URL? {
        switch host {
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
        phase == .editing && apiBaseURL != nil && !trimmedToken.isEmpty
    }

    private var trimmedToken: String {
        personalAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Checks the token, then saves the account.
    func submit() {
        guard canSubmit, let apiBaseURL else { return }
        errorMessage = nil
        let token = AccessToken(trimmedToken)
        task = Task {
            do {
                try await save(token, apiBaseURL: apiBaseURL)
            } catch is CancellationError {
                phase = .editing
            } catch {
                errorMessage = error.localizedDescription
                phase = .editing
            }
        }
    }

    /// Stops checking the token.
    func cancel() {
        task?.cancel()
        task = nil
        phase = .editing
    }

    /// Waits for a submitted sign-in to finish, so tests needn't poll ``phase``.
    func waitForSubmission() async {
        await task?.value
    }

    /// Looks up who the token belongs to, then saves the account and token.
    private func save(_ token: AccessToken, apiBaseURL: URL) async throws {
        phase = .verifying
        let user = try await GitLabClient(baseURL: apiBaseURL, session: session).currentUser(token: token)
        try Task.checkCancellation()
        let account = Account(kind: .gitlab, baseURL: apiBaseURL, login: user.username, userID: String(user.id))
        phase = .finished(try accounts.add(account, token: token.value))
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
