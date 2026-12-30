import Foundation

/// A to-do from `GET /todos`: something that needs the user's attention.
public struct Todo: Decodable, Sendable, Hashable, Identifiable {
    /// The to-do ID.
    public let id: Int

    /// The project the target belongs to; `nil` for group-level targets such as epics.
    public let project: Project?

    /// The group the target belongs to, for group-level targets.
    public let group: Group?

    /// The user whose action created the to-do.
    public internal(set) var author: User?

    /// What created the to-do, such as `mentioned` or `review_requested`.
    public let actionName: TodoAction

    /// What the to-do is about, such as `Issue` or `MergeRequest`.
    public let targetType: TargetType

    /// The issue, merge request or other target, when GitLab includes it.
    public let target: Target?

    /// The target's web URL.
    public let targetURL: URL?

    /// The to-do's text, such as the comment that mentioned the user.
    public let body: String?

    /// Whether the to-do is pending or done.
    public let state: TodoState

    /// When the to-do was created.
    public let createdAt: Date

    /// When the to-do last changed.
    public let updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, project, group, author, target, body, state
        case actionName = "action_name"
        case targetType = "target_type"
        case targetURL = "target_url"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        project = try container.decodeIfPresent(Project.self, forKey: .project)
        group = try? container.decodeIfPresent(Group.self, forKey: .group)
        author = try container.decodeIfPresent(User.self, forKey: .author)
        actionName = try container.decode(TodoAction.self, forKey: .actionName)
        targetType = try container.decode(TargetType.self, forKey: .targetType)
        // Targets differ by type (a commit's ID is a SHA), so a shape this version doesn't
        // expect drops the target rather than the whole list.
        target = try? container.decodeIfPresent(Target.self, forKey: .target)
        targetURL = try container.decodeIfPresent(URL.self, forKey: .targetURL)
        body = try container.decodeIfPresent(String.self, forKey: .body)
        state = try container.decode(TodoState.self, forKey: .state)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

/// The project fields included in a to-do.
public struct Project: Decodable, Sendable, Hashable, Identifiable {
    /// The project ID.
    public let id: Int

    /// The project name without its namespace.
    public let name: String

    /// The `namespace/project` path, such as `gitlab-org/cli`.
    public let pathWithNamespace: String

    enum CodingKeys: String, CodingKey {
        case id, name
        case pathWithNamespace = "path_with_namespace"
    }
}

/// The group fields included in a group-level to-do.
public struct Group: Decodable, Sendable, Hashable, Identifiable {
    /// The group ID.
    public let id: Int

    /// The group name.
    public let name: String?

    /// The full path, such as `gitlab-org/quality`.
    public let fullPath: String?

    enum CodingKeys: String, CodingKey {
        case id, name
        case fullPath = "full_path"
    }
}

/// The fields this Kit reads from a to-do's target. Every field is optional because
/// targets differ by type.
public struct Target: Decodable, Sendable, Hashable {
    /// The issue or merge request number within its project.
    public let iid: Int?

    /// The target's title.
    public let title: String?

    /// The target's state, such as `opened` or `merged`.
    public let state: TargetState?

    /// Whether an issue is confidential, which hides it even in a public project.
    public let isConfidential: Bool?

    /// The user who created the target.
    public let author: User?

    /// The target's web URL.
    public let webURL: URL?

    /// When the target was created.
    public let createdAt: Date?

    /// When the target last changed.
    public let updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case iid, title, state, author
        case isConfidential = "confidential"
        case webURL = "web_url"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        iid = try? container.decodeIfPresent(Int.self, forKey: .iid)
        title = try? container.decodeIfPresent(String.self, forKey: .title)
        state = try? container.decodeIfPresent(TargetState.self, forKey: .state)
        isConfidential = try? container.decodeIfPresent(Bool.self, forKey: .isConfidential)
        author = try? container.decodeIfPresent(User.self, forKey: .author)
        webURL = try? container.decodeIfPresent(URL.self, forKey: .webURL)
        createdAt = try? container.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try? container.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

/// What created a to-do, such as `mentioned`.
///
/// Unknown values decode as-is so new actions don't break decoding.
public struct TodoAction: RawRepresentable, Codable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let assigned = TodoAction(rawValue: "assigned")
    public static let mentioned = TodoAction(rawValue: "mentioned")
    public static let buildFailed = TodoAction(rawValue: "build_failed")
    public static let marked = TodoAction(rawValue: "marked")
    public static let approvalRequired = TodoAction(rawValue: "approval_required")
    public static let unmergeable = TodoAction(rawValue: "unmergeable")
    public static let directlyAddressed = TodoAction(rawValue: "directly_addressed")
    public static let mergeTrainRemoved = TodoAction(rawValue: "merge_train_removed")
    public static let reviewRequested = TodoAction(rawValue: "review_requested")
    public static let memberAccessRequested = TodoAction(rawValue: "member_access_requested")
    public static let reviewSubmitted = TodoAction(rawValue: "review_submitted")
}

/// What a to-do is about, such as `Issue` or `MergeRequest`.
///
/// Unknown values decode as-is so new types don't break decoding.
public struct TargetType: RawRepresentable, Codable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let issue = TargetType(rawValue: "Issue")
    public static let mergeRequest = TargetType(rawValue: "MergeRequest")
    public static let commit = TargetType(rawValue: "Commit")
    public static let epic = TargetType(rawValue: "Epic")
    public static let workItem = TargetType(rawValue: "WorkItem")
    public static let design = TargetType(rawValue: "DesignManagement::Design")
    public static let alert = TargetType(rawValue: "AlertManagement::Alert")
    public static let vulnerability = TargetType(rawValue: "Vulnerability")
    public static let project = TargetType(rawValue: "Project")
    public static let namespace = TargetType(rawValue: "Namespace")
}

/// A to-do's state.
///
/// Unknown values decode as-is so new states don't break decoding.
public struct TodoState: RawRepresentable, Codable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let pending = TodoState(rawValue: "pending")
    public static let done = TodoState(rawValue: "done")
}

/// An issue's or merge request's state.
///
/// Unknown values decode as-is so new states don't break decoding.
public struct TargetState: RawRepresentable, Codable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let opened = TargetState(rawValue: "opened")
    public static let closed = TargetState(rawValue: "closed")
    public static let merged = TargetState(rawValue: "merged")
    public static let locked = TargetState(rawValue: "locked")
}
