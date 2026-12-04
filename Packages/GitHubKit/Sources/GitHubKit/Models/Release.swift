import Foundation

/// A release, fetched from a release notification's subject URL.
///
/// Notifications point at a release by numeric ID, but its web page is keyed by tag,
/// so ``htmlURL`` is the only reliable link.
public struct Release: Decodable, Sendable, Hashable {
    /// The release's tag, such as `v1.0.0`.
    public let tagName: String

    /// The release's title, or `nil` to show the tag.
    public let name: String?

    /// The release's web URL, such as `https://github.com/octocat/Hello-World/releases/tag/v1.0.0`.
    public let htmlURL: URL

    /// Who published the release.
    public let author: User?

    /// When the release was created.
    public let createdAt: Date?

    /// When the release was published, or `nil` for a draft.
    public let publishedAt: Date?

    enum CodingKeys: String, CodingKey {
        case name, author
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case createdAt = "created_at"
        case publishedAt = "published_at"
    }
}
