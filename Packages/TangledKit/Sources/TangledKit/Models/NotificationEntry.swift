import Foundation

/// A notification from ``TangledClient/notifications(token:options:)``.
///
/// Named to avoid Foundation's `Notification`.
public struct NotificationEntry: Decodable, Sendable, Hashable {
    /// The notification's key, passed back unchanged to ``TangledClient/updateSeen(uri:read:token:)``.
    ///
    /// Usually the address of the record that caused it, such as a comment.
    public let uri: String

    /// What happened.
    public let type: NotificationType

    /// Whether it's about work or social activity.
    public let category: NotificationCategory

    /// The DID of the user who caused it.
    public let actorDid: String

    /// Whether it's read.
    public let read: Bool

    /// When it was created.
    public let createdAt: Date

    /// The DID of the related repository, if any.
    public let repoDid: String?

    /// The address of the related issue, if any.
    public let issueAt: String?

    /// The address of the related pull request, if any.
    public let pullAt: String?
}

/// What a notification is about. Unknown values decode, since the service adds types.
public struct NotificationType: RawRepresentable, Decodable, Sendable, Hashable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let issueCreated = Self(rawValue: "issue_created")
    public static let issueCommented = Self(rawValue: "issue_commented")
    public static let issueClosed = Self(rawValue: "issue_closed")
    public static let issueReopened = Self(rawValue: "issue_reopen")
    public static let issueAssigned = Self(rawValue: "issue_assigned")
    public static let issueUnassigned = Self(rawValue: "issue_unassigned")
    public static let pullCreated = Self(rawValue: "pull_created")
    public static let pullCommented = Self(rawValue: "pull_commented")
    public static let pullMerged = Self(rawValue: "pull_merged")
    public static let pullClosed = Self(rawValue: "pull_closed")
    public static let pullReopened = Self(rawValue: "pull_reopen")
    public static let pullAssigned = Self(rawValue: "pull_assigned")
    public static let pullUnassigned = Self(rawValue: "pull_unassigned")
    public static let userMentioned = Self(rawValue: "user_mentioned")
    public static let knotInvited = Self(rawValue: "knot_invited")
    public static let collaboratorInvited = Self(rawValue: "collaborator_invited")
    public static let orgMemberInvited = Self(rawValue: "org_member_invited")
}

/// A notification's broad category.
public struct NotificationCategory: RawRepresentable, Decodable, Sendable, Hashable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    /// Issues, pull requests, mentions and invitations.
    public static let work = Self(rawValue: "work")
    /// Stars and follows.
    public static let social = Self(rawValue: "social")
}

/// Query options for ``TangledClient/notifications(token:options:)``.
public struct NotificationListOptions: Sendable, Hashable {
    /// Whether to leave out read notifications.
    public var unreadOnly: Bool

    /// Only this category, or `nil` for all.
    public var category: NotificationCategory?

    /// How many to return. The service caps it at 100 and has no further pages.
    public var limit: Int

    /// Creates options. The defaults list the newest 100 of every kind.
    public init(unreadOnly: Bool = false, category: NotificationCategory? = nil, limit: Int = 100) {
        self.unreadOnly = unreadOnly
        self.category = category
        self.limit = limit
    }
}
