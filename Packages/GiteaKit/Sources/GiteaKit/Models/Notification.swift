import Foundation

/// A notification thread from `GET /notifications`.
public struct NotificationThread: Decodable, Sendable, Hashable, Identifiable {
    /// The thread ID.
    public let id: Int

    /// The repository the thread belongs to.
    public internal(set) var repository: Repository

    /// What the thread is about.
    public let subject: NotificationSubject

    /// Whether the thread is unread.
    public let unread: Bool

    /// Whether the user pinned the thread.
    public let pinned: Bool

    /// When the thread last changed.
    public let updatedAt: Date

    /// The thread's API URL.
    public let url: URL?

    enum CodingKeys: String, CodingKey {
        case id, repository, subject, unread, pinned, url
        case updatedAt = "updated_at"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        repository = try container.decode(Repository.self, forKey: .repository)
        subject = try container.decode(NotificationSubject.self, forKey: .subject)
        unread = try container.decodeIfPresent(Bool.self, forKey: .unread) ?? false
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        url = try? container.decodeIfPresent(URL.self, forKey: .url)
    }
}

/// The issue, pull request, commit or repository a notification is about.
public struct NotificationSubject: Decodable, Sendable, Hashable {
    /// The subject's title.
    public let title: String

    /// What the subject is.
    public let type: SubjectType

    /// The issue's or pull request's state; empty for other subjects.
    public let state: SubjectState?

    /// The subject's API URL.
    public let url: URL?

    /// The subject's web page.
    public let htmlURL: URL?

    /// The latest comment's API URL, if any.
    public let latestCommentURL: URL?

    /// The latest comment's web page, if any.
    public let latestCommentHTMLURL: URL?

    enum CodingKeys: String, CodingKey {
        case title, type, state, url
        case htmlURL = "html_url"
        case latestCommentURL = "latest_comment_url"
        case latestCommentHTMLURL = "latest_comment_html_url"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        type = try container.decode(SubjectType.self, forKey: .type)
        // Servers send "" for subjects without a state, which shouldn't become a state.
        let state = try container.decodeIfPresent(String.self, forKey: .state)
        self.state = state.flatMap { $0.isEmpty ? nil : SubjectState(rawValue: $0) }
        // Empty strings don't decode as URLs; treat them as missing.
        url = try? container.decodeIfPresent(URL.self, forKey: .url)
        htmlURL = try? container.decodeIfPresent(URL.self, forKey: .htmlURL)
        latestCommentURL = try? container.decodeIfPresent(URL.self, forKey: .latestCommentURL)
        latestCommentHTMLURL = try? container.decodeIfPresent(URL.self, forKey: .latestCommentHTMLURL)
    }

    /// The issue or pull request number: the last path component of ``url`` or ``htmlURL``.
    public var number: Int? {
        guard type == .issue || type == .pull else { return nil }
        return (url ?? htmlURL).flatMap { Int($0.lastPathComponent) }
    }
}

/// What a notification is about.
///
/// Unknown values decode as-is so new types don't break decoding.
public struct SubjectType: RawRepresentable, Codable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let issue = SubjectType(rawValue: "Issue")
    public static let pull = SubjectType(rawValue: "Pull")
    public static let commit = SubjectType(rawValue: "Commit")
    public static let repository = SubjectType(rawValue: "Repository")
}

/// An issue's or pull request's state.
///
/// Unknown values decode as-is so new states don't break decoding.
public struct SubjectState: RawRepresentable, Codable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let open = SubjectState(rawValue: "open")
    public static let closed = SubjectState(rawValue: "closed")
    public static let merged = SubjectState(rawValue: "merged")
}

/// The status a notification can be listed by or changed to.
public struct NotificationStatus: RawRepresentable, Codable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let unread = NotificationStatus(rawValue: "unread")
    public static let read = NotificationStatus(rawValue: "read")
    public static let pinned = NotificationStatus(rawValue: "pinned")
}
