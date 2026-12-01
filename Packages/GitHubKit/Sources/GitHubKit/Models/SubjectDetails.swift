import Foundation

/// State fields shared by issues and pull requests, fetched from a subject's API URL.
///
/// Notifications don't carry state, so this costs one request per subject. Cache it.
public struct SubjectDetails: Decodable, Sendable, Hashable {
    /// The issue or pull request number.
    public let number: Int

    /// `open` or `closed`.
    public let state: String

    /// Why an issue was closed, such as `completed` or `not_planned`. Issues only.
    public let stateReason: StateReason?

    /// Whether a pull request was merged. Pull requests only.
    public let merged: Bool?

    /// The item's web URL.
    public let htmlURL: URL

    /// The item's author.
    public let user: User?

    /// When the item was created.
    public let createdAt: Date?

    /// When the item was closed.
    public let closedAt: Date?

    enum CodingKeys: String, CodingKey {
        case number, state, merged, user
        case stateReason = "state_reason"
        case htmlURL = "html_url"
        case createdAt = "created_at"
        case closedAt = "closed_at"
    }

    /// Whether the item is open.
    public var isOpen: Bool { state == "open" }
}

/// Why an issue was closed or reopened.
///
/// Unknown values decode as-is so new reasons don't break decoding.
public struct StateReason: RawRepresentable, Codable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let completed = StateReason(rawValue: "completed")
    public static let notPlanned = StateReason(rawValue: "not_planned")
    public static let duplicate = StateReason(rawValue: "duplicate")
    public static let reopened = StateReason(rawValue: "reopened")
}
