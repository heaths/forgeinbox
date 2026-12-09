import Foundation

/// An OAuth or personal access token.
///
/// OAuth apps with token expiration enabled issue tokens that expire after eight hours and
/// come with a refresh token; see ``DeviceFlow/refresh(_:)``. Personal access tokens and
/// tokens from apps without expiration have no ``expiresAt`` or ``refreshToken``.
///
/// The description is redacted so the secret can't leak into logs by accident.
public struct AccessToken: Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The secret value sent in the `Authorization` header.
    public let value: String

    /// The scopes granted, when known.
    public let scopes: [String]

    /// When ``value`` stops working, or `nil` if it doesn't expire.
    public let expiresAt: Date?

    /// The single-use token that gets a new access token, if any.
    public let refreshToken: String?

    /// When ``refreshToken`` stops working, or `nil` if unknown.
    public let refreshTokenExpiresAt: Date?

    /// Creates a token, for example from a stored personal access token.
    public init(
        _ value: String,
        scopes: [String] = [],
        expiresAt: Date? = nil,
        refreshToken: String? = nil,
        refreshTokenExpiresAt: Date? = nil
    ) {
        self.value = value
        self.scopes = scopes
        self.expiresAt = expiresAt
        self.refreshToken = refreshToken
        self.refreshTokenExpiresAt = refreshTokenExpiresAt
    }

    public var description: String {
        "AccessToken(<redacted>, scopes: \(scopes), expiresAt: \(expiresAt.map(String.init(describing:)) ?? "never"), refreshable: \(refreshToken != nil))"
    }

    public var debugDescription: String { description }
}
