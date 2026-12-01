import Foundation

/// A notification thread from `GET /notifications`.
public struct NotificationThread: Decodable, Sendable, Hashable, Identifiable {
    /// The thread ID, stable across updates.
    public let id: String

    /// The repository the thread belongs to.
    public let repository: Repository

    /// The issue, pull request or other item the thread is about.
    public let subject: NotificationSubject

    /// Why the user received this notification.
    public let reason: NotificationReason

    /// Whether the thread is unread.
    public let unread: Bool

    /// When the thread last changed.
    public let updatedAt: Date

    /// When the user last read the thread.
    public let lastReadAt: Date?

    /// The thread's API URL.
    public let url: URL

    /// The thread subscription's API URL.
    public let subscriptionURL: URL?

    enum CodingKeys: String, CodingKey {
        case id, repository, subject, reason, unread, url
        case updatedAt = "updated_at"
        case lastReadAt = "last_read_at"
        case subscriptionURL = "subscription_url"
    }

    /// A browser URL for the subject, built from its API URL without another request.
    ///
    /// Falls back to the repository page when the subject has no API URL.
    public var webURL: URL {
        subject.url.flatMap(Self.webURL(forAPIURL:)) ?? repository.htmlURL
    }

    /// Converts a REST API URL to the matching web URL.
    ///
    /// Handles `api.github.com` and GitHub Enterprise Server (`<host>/api/v3`).
    /// Returns `nil` for URLs that don't point into `/repos/`.
    public static func webURL(forAPIURL apiURL: URL) -> URL? {
        guard var components = URLComponents(url: apiURL, resolvingAgainstBaseURL: false) else { return nil }

        // Strip the API prefix: a separate "api." host on github.com, or "/api/v3" on GHES.
        var path = components.path
        if let host = components.host, host.hasPrefix("api.") {
            components.host = String(host.dropFirst("api.".count))
        } else if path.hasPrefix("/api/v3/") {
            path = String(path.dropFirst("/api/v3".count))
        }

        guard path.hasPrefix("/repos/") else { return nil }
        path = String(path.dropFirst("/repos".count))

        // The API says "pulls" and "commits"; the web uses "pull" and "commit".
        var segments = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if segments.count > 3 {
            switch segments[3] {
            case "pulls": segments[3] = "pull"
            case "commits": segments[3] = "commit"
            default: break
            }
        }
        components.path = segments.joined(separator: "/")
        return components.url
    }
}

/// The item a notification thread is about.
public struct NotificationSubject: Decodable, Sendable, Hashable {
    /// The item's title.
    public let title: String

    /// The item's API URL, absent for some types such as discussions.
    public let url: URL?

    /// The API URL of the latest comment, if any.
    public let latestCommentURL: URL?

    /// The item type, such as `Issue` or `PullRequest`.
    public let type: SubjectType

    enum CodingKeys: String, CodingKey {
        case title, url, type
        case latestCommentURL = "latest_comment_url"
    }
}

/// A notification subject type, such as `Issue` or `PullRequest`.
///
/// Unknown values decode as-is so new types don't break decoding.
public struct SubjectType: RawRepresentable, Codable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let issue = SubjectType(rawValue: "Issue")
    public static let pullRequest = SubjectType(rawValue: "PullRequest")
    public static let discussion = SubjectType(rawValue: "Discussion")
    public static let commit = SubjectType(rawValue: "Commit")
    public static let release = SubjectType(rawValue: "Release")
    public static let checkSuite = SubjectType(rawValue: "CheckSuite")
}

/// Why the user received a notification, such as `mention` or `review_requested`.
///
/// Unknown values decode as-is so new reasons don't break decoding.
public struct NotificationReason: RawRepresentable, Codable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let assign = NotificationReason(rawValue: "assign")
    public static let author = NotificationReason(rawValue: "author")
    public static let ciActivity = NotificationReason(rawValue: "ci_activity")
    public static let comment = NotificationReason(rawValue: "comment")
    public static let manual = NotificationReason(rawValue: "manual")
    public static let mention = NotificationReason(rawValue: "mention")
    public static let reviewRequested = NotificationReason(rawValue: "review_requested")
    public static let stateChange = NotificationReason(rawValue: "state_change")
    public static let subscribed = NotificationReason(rawValue: "subscribed")
    public static let teamMention = NotificationReason(rawValue: "team_mention")
}
