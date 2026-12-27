import Foundation

/// An issue or pull request (`org.tangled.track.ticket`).
public struct Ticket: Decodable, Sendable, Hashable {
    /// The title, whose text is inline Markdown.
    public struct Title: Decodable, Sendable, Hashable {
        public let text: String
    }

    public let title: Title
    public let state: TicketState
    public let createdAt: Date?

    /// The branch a pull request targets. Issues have none.
    public let targetBranch: String?

    /// Whether this is a pull request rather than an issue.
    public var isPull: Bool { targetBranch != nil }
}

/// A ticket's state. Unknown values decode.
public struct TicketState: RawRepresentable, Decodable, Sendable, Hashable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let open = Self(rawValue: "open")
    public static let closed = Self(rawValue: "closed")
    /// Merged for a pull request; done for an issue.
    public static let completed = Self(rawValue: "completed")
}

/// A repository (`org.tangled.repo.manifest`).
public struct Repository: Decodable, Sendable, Hashable {
    /// The repository's name and owner.
    public struct Declaration: Decodable, Sendable, Hashable {
        public let name: String
        /// The owner's DID.
        public let owner: String
    }

    public let declaration: Declaration
}

/// The parts of an `at://` address.
public struct RecordAddress: Sendable, Hashable {
    /// Issues and pull requests; the only collection ``TangledClient/tickets(at:)`` accepts.
    public static let ticketCollection = "org.tangled.track.ticket"
    /// Comments on issues and pull requests.
    public static let commentCollection = "org.tangled.feed.comment"

    /// The DID of the repository or account that holds the record.
    public let did: String
    /// The record's type, such as `org.tangled.track.ticket`.
    public let collection: String
    /// The record's key: a ticket's number, or a timestamp-based ID.
    public let key: String

    /// Reads `at://did/collection/key`, or returns `nil` for anything else.
    public init?(_ uri: String) {
        guard uri.hasPrefix("at://") else { return nil }
        let parts = uri.dropFirst("at://".count).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        did = String(parts[0])
        collection = String(parts[1])
        key = String(parts[2])
    }
}
