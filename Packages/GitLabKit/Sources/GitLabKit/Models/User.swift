import Foundation

/// A GitLab user, as returned by `GET /user` and in to-dos.
public struct User: Decodable, Sendable, Hashable, Identifiable {
    /// The user ID.
    public let id: Int

    /// The username, used in mentions and URLs.
    public let username: String

    /// The display name.
    public let name: String?

    /// The avatar image URL, made absolute by ``GitLabClient``.
    public internal(set) var avatarURL: URL?

    /// The profile's web URL.
    public let webURL: URL?

    /// Creates a user.
    public init(id: Int, username: String, name: String? = nil, avatarURL: URL? = nil, webURL: URL? = nil) {
        self.id = id
        self.username = username
        self.name = name
        self.avatarURL = avatarURL
        self.webURL = webURL
    }

    enum CodingKeys: String, CodingKey {
        case id, username, name
        case avatarURL = "avatar_url"
        case webURL = "web_url"
    }
}
