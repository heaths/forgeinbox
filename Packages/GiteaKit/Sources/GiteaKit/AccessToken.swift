import Foundation

/// A personal access token or an OAuth access token.
///
/// OAuth tokens expire after an hour and come with a refresh token; see
/// ``AuthorizationCodeFlow/refresh(_:)``. Personal access tokens have no ``expiresAt`` or
/// ``refreshToken``.
///
/// The description is redacted so the secret can't leak into logs by accident.
public struct AccessToken: Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The secret value sent in the `Authorization` header.
    public let value: String

    /// The scopes granted, when known.
    public let scopes: [String]

    /// When ``value`` stops working, or `nil` if unknown or it doesn't expire.
    public let expiresAt: Date?

    /// The token that gets a new access token, if any.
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
