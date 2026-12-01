import Foundation

/// An OAuth or personal access token.
///
/// The description is redacted so the secret can't leak into logs by accident.
public struct AccessToken: Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The secret value sent in the `Authorization` header.
    public let value: String

    /// The scopes granted, when known.
    public let scopes: [String]

    /// Creates a token from a stored secret.
    public init(_ value: String, scopes: [String] = []) {
        self.value = value
        self.scopes = scopes
    }

    public var description: String { "AccessToken(<redacted>, scopes: \(scopes))" }
    public var debugDescription: String { description }
}
