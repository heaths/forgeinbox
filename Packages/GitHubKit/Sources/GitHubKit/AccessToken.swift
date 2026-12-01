import Foundation

/// An OAuth or personal access token, with its refresh token when the token expires.
///
/// The description is redacted so the secrets can't leak into logs by accident.
public struct AccessToken: Codable, Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The secret value sent in the `Authorization` header.
    public let value: String

    /// The scopes granted, when known.
    public let scopes: [String]

    /// When ``value`` stops working, or `nil` if it doesn't expire.
    public let expiresAt: Date?

    /// The single-use secret that gets a new token, or `nil` if the token can't be refreshed.
    public let refreshToken: String?

    /// When ``refreshToken`` stops working, if known.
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

    /// Whether the token has expired, or will within `leeway` of `date`.
    ///
    /// The leeway covers clock differences and the time a request takes.
    public func isExpired(at date: Date = .now, leeway: TimeInterval = 300) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSince(date) <= leeway
    }

    /// Whether the token can be refreshed at `date`.
    public func canRefresh(at date: Date = .now) -> Bool {
        guard refreshToken != nil else { return false }
        return refreshTokenExpiresAt.map { $0 > date } ?? true
    }

    public var description: String { "AccessToken(<redacted>, scopes: \(scopes), expiresAt: \(expiresAt.map { "\($0)" } ?? "never"))" }
    public var debugDescription: String { description }
}
