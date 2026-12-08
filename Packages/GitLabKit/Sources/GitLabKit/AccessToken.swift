import Foundation

/// A personal, project, group or OAuth access token.
///
/// The description is redacted so the secret can't leak into logs by accident.
public struct AccessToken: Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The secret value sent in the `Authorization` header.
    public let value: String

    /// Creates a token, for example from a stored personal access token.
    public init(_ value: String) {
        self.value = value
    }

    public var description: String { "AccessToken(<redacted>)" }
    public var debugDescription: String { description }
}
