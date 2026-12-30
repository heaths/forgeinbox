import Foundation

/// The repository fields included in a notification.
public struct Repository: Decodable, Sendable, Hashable, Identifiable {
    /// The repository ID.
    public let id: Int

    /// The repository name without its owner.
    public let name: String

    /// The `owner/name` path, such as `forgejo/forgejo`.
    public let fullName: String

    /// The repository's web page.
    public let htmlURL: URL?

    /// The user or organization that owns the repository.
    public internal(set) var owner: User

    /// Whether the repository is private, or `true` if the server didn't say.
    public let isPrivate: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, owner
        case fullName = "full_name"
        case htmlURL = "html_url"
        case isPrivate = "private"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        fullName = try container.decode(String.self, forKey: .fullName)
        htmlURL = try? container.decodeIfPresent(URL.self, forKey: .htmlURL)
        owner = try container.decode(User.self, forKey: .owner)
        isPrivate = try container.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? true
    }
}
