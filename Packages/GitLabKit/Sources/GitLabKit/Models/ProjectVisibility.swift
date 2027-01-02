import Foundation

/// Who can see a project.
public struct ProjectVisibility: RawRepresentable, Codable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    /// Anyone, without signing in.
    public static let `public` = ProjectVisibility(rawValue: "public")

    /// Any signed-in user of the instance, except external users.
    public static let `internal` = ProjectVisibility(rawValue: "internal")

    /// Only the project's members.
    public static let `private` = ProjectVisibility(rawValue: "private")
}
