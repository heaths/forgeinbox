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

    init(id: UUID = UUID(), kind: ForgeKind, baseURL: URL, login: String, userID: String? = nil) {
        self.id = id
        self.kind = kind
        self.baseURL = baseURL
        self.login = login
        self.userID = userID
    }
}
