import Foundation

/// One user on one forge instance.
///
/// Each account has its own adapter, state file, poll timer and Keychain item.
nonisolated struct Account: Identifiable, Codable, Hashable, Sendable {
    /// A stable ID assigned when the account is added. Never derived from the URL or login.
    let id: UUID

    /// The forge service.
    var kind: ForgeKind

    /// The API root, such as `https://api.github.com`.
    var baseURL: URL

    /// The user's login, for display.
    var login: String

    /// The user's ID on the host, if known.
    var userID: String?

    /// The client ID of the OAuth app that issued the account's token, or `nil` for a personal
    /// access token. Refreshing a token needs the same client ID. Not a secret.
    var oauthClientID: String?

    init(id: UUID = UUID(), kind: ForgeKind, baseURL: URL, login: String, userID: String? = nil, oauthClientID: String? = nil) {
        self.id = id
        self.kind = kind
        self.baseURL = baseURL
        self.login = login
        self.userID = userID
        self.oauthClientID = oauthClientID
    }
}

nonisolated extension Account {
    /// The host people browse to, such as "github.com" for `https://api.github.com`.
    var webHost: String {
        let host = baseURL.host() ?? baseURL.absoluteString
        return host.hasPrefix("api.") ? String(host.dropFirst(4)) : host
    }

    /// Whether the account is on a server that a company or person runs themselves, rather than
    /// on the service's public site.
    var isSelfHosted: Bool {
        switch kind {
        case .github: webHost != "github.com"
        case .gitlab: webHost != "gitlab.com"
        case .gitea: webHost != "gitea.com"
        case .codeberg: webHost != "codeberg.org"
        case .forgejo: true
        case .tangled: false
        }
    }
}
