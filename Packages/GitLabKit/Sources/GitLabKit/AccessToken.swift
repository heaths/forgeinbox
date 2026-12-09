import Foundation

/// A personal, project, group or OAuth access token.
///
/// OAuth tokens expire after two hours and come with a refresh token; see
/// ``DeviceFlow/refresh(_:)``. Personal access tokens have no ``expiresAt`` or ``refreshToken``
/// here, even though GitLab gives them an expiry date of their own.
///
/// The description is redacted so the secret can't leak into logs by accident.
public struct AccessToken: Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The secret value sent in the `Authorization` header.
    public let value: String

    /// The scopes granted, when known.
    public let scopes: [String]

    /// When ``value`` stops working, or `nil` if unknown or it doesn't expire.
    public let expiresAt: Date?

    /// The single-use token that gets a new access token, if any.
    public let refreshToken: String?

    /// Creates a token, for example from a stored personal access token.
    public init(_ value: String, scopes: [String] = [], expiresAt: Date? = nil, refreshToken: String? = nil) {
        self.value = value
        self.scopes = scopes
        self.expiresAt = expiresAt
        self.refreshToken = refreshToken
    }

    public var description: String {
        "AccessToken(<redacted>, scopes: \(scopes), expiresAt: \(expiresAt.map(String.init(describing:)) ?? "never"), refreshable: \(refreshToken != nil))"
    }

    public var debugDescription: String { description }
}
