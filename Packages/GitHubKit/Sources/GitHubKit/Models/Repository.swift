import Foundation

/// The repository fields included in a notification thread.
public struct Repository: Decodable, Sendable, Hashable, Identifiable {
    /// The repository ID.
    public let id: Int

    /// The repository name without its owner.
    public let name: String

    /// The `owner/name` form.
    public let fullName: String

    /// The owning user or organization.
    public let owner: User

    /// Whether the repository is private.
    public let isPrivate: Bool

    /// The repository's web URL.
    public let htmlURL: URL

    enum CodingKeys: String, CodingKey {
        case id, name, owner
        case fullName = "full_name"
        case isPrivate = "private"
        case htmlURL = "html_url"
    }
}

/// A GitHub user or organization.
public struct User: Decodable, Sendable, Hashable, Identifiable {
    /// The user ID.
    public let id: Int

    /// The login name.
    public let login: String

    /// The avatar image URL.
    public let avatarURL: URL?

    enum CodingKeys: String, CodingKey {
        case id, login
        case avatarURL = "avatar_url"
    }
}
