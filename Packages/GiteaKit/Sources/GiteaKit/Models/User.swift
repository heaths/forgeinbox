import Foundation

/// A user or organization, as returned by `GET /user` and in repositories.
public struct User: Decodable, Sendable, Hashable, Identifiable {
    /// The user ID.
    public let id: Int

    /// The username, used in mentions and URLs.
    public let login: String

    /// The display name, if set.
    public let fullName: String?

    /// The avatar image URL, made absolute by ``GiteaClient``.
    public internal(set) var avatarURL: URL?

    /// Creates a user.
    public init(id: Int, login: String, fullName: String? = nil, avatarURL: URL? = nil) {
        self.id = id
        self.login = login
        self.fullName = fullName
        self.avatarURL = avatarURL
    }

    enum CodingKeys: String, CodingKey {
        case id, login
        case fullName = "full_name"
        case avatarURL = "avatar_url"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        login = try container.decode(String.self, forKey: .login)
        let fullName = try container.decodeIfPresent(String.self, forKey: .fullName)
        self.fullName = fullName?.isEmpty == true ? nil : fullName
        avatarURL = try? container.decodeIfPresent(URL.self, forKey: .avatarURL)
    }
}

/// Which server software an instance runs. They share an API but not a name.
public enum ServerFlavor: String, Sendable, Hashable, CaseIterable {
    case gitea
    case forgejo
}
