import Foundation

/// A session with a PDS that the user authorized in the browser. The description is redacted.
///
/// It's bound to ``key`` and to this device: never sync it. Servers end a public client's session
/// after two weeks at most, however often it's refreshed.
public struct OAuthSession: Sendable, Hashable, Codable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The account's DID.
    public let did: String

    /// The authorization server that issued the tokens, which is the only one that can refresh them.
    public let issuer: URL

    /// The short-lived token sent with requests to the PDS.
    public let accessToken: String

    /// The single-use token that gets a new session. See ``AuthorizationCodeFlow/refresh(_:)``.
    public let refreshToken: String?

    /// When ``accessToken`` stops working, or `nil` if the server didn't say.
    public let expiresAt: Date?

    /// The scopes the server granted.
    public let scopes: [String]

    /// The key every request must be signed with.
    public let key: DPoPKey

    /// Creates a session.
    public init(did: String, issuer: URL, accessToken: String, refreshToken: String?, expiresAt: Date?, scopes: [String], key: DPoPKey) {
        self.did = did
        self.issuer = issuer
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.scopes = scopes
        self.key = key
    }

    public var description: String {
        "OAuthSession(<redacted>, expiresAt: \(expiresAt.map(String.init(describing:)) ?? "unknown"), refreshable: \(refreshToken != nil))"
    }

    public var debugDescription: String { description }
}
