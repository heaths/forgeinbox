import Foundation

/// A notification, to-do or similar item from any forge, in one shared shape.
nonisolated struct InboxItem: Identifiable, Hashable, Sendable {
    /// Unique across accounts: the account ID plus ``serviceID``.
    var id: String { "\(accountID.uuidString):\(serviceID)" }

    /// The account the item belongs to.
    let accountID: UUID

    /// The service's own ID for the item, such as a GitHub thread ID.
    let serviceID: String

    /// The repository's host, so same-named repositories on different hosts stay apart.
    let repositoryHost: String

    /// The repository's `owner/name`.
    let repositoryFullName: String

    /// The issue or pull request number, if the item has one.
    let number: Int?

    /// The item's title.
    let title: String

    /// What the item is.
    let kind: ItemKind

    /// The item's state, used to color its icon.
    let state: ItemState

    /// Why the user got the item, if the service says.
    let reason: ItemReason?

    /// Avatar URLs, most relevant first. The UI shows at most two.
    let avatarURLs: [URL]

    /// When the item last changed.
    let updatedAt: Date

    /// When the item was created, if known.
    let createdAt: Date?

    /// Where clicking the item goes.
    let webURL: URL

    /// Whether the item is unread.
    let unread: Bool

    /// Whether some people can't see the item on the service. Unless the service says it's
    /// public, assume it isn't.
    var isPrivate = true
}

/// What an inbox item is about.
nonisolated enum ItemKind: String, Codable, CaseIterable, Sendable {
    case issue
    case pullRequest
    case discussion
    case commit
    case release
    case other
}

/// An inbox item's state, mapped to the icon colors in the plan's Branding section.
nonisolated enum ItemState: String, Codable, Sendable {
    /// Open (green).
    case open

    /// Closed as completed (purple). Issues only.
    case completed

    /// Merged (purple). Pull requests only.
    case merged

    /// Answered (purple). Discussions only.
    case answered

    /// Closed for another reason, or without a known reason (gray for issues, red for pull requests).
    case closed

    /// Not known, for example when the state request failed.
    case unknown
}

/// Why an item is in the inbox: a shared label plus the service's own value.
nonisolated struct ItemReason: Hashable, Sendable {
    /// The label shown in the UI, such as "review requested".
    let label: String

    /// The service's raw value, such as `review_requested`.
    let rawValue: String
}
