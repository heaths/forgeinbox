import Foundation

/// A signed-in session with a PDS. The description is redacted.
public struct Session: Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The account's DID.
    public let did: String

    /// The short-lived token sent with requests to the PDS.
    public let accessToken: String

    /// The single-use token that gets a new session. See ``PDSClient/refreshSession(_:)``.
    public let refreshToken: String

    /// Creates a session.
    public init(did: String, accessToken: String, refreshToken: String) {
        self.did = did
        self.accessToken = accessToken
        self.refreshToken = refreshToken
    }

    public var description: String { "Session(<redacted>)" }
    public var debugDescription: String { description }

    /// Whether the session came from the account's main password, which can do everything.
    ///
    /// Reads the token's `scope`. Servers that use other tokens or scopes count as fine, since
    /// PDS software varies.
    var usesMainPassword: Bool {
        struct Claims: Decodable { let scope: String? }
        let parts = accessToken.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return false }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload) else { return false }
        return (try? JSONDecoder().decode(Claims.self, from: data))?.scope == "com.atproto.access"
    }
}

/// A token for one method of one service, signed by the user's PDS. The description is redacted.
public struct ServiceToken: Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The secret sent in the `Authorization` header.
    public let value: String

    /// When the token stops working.
    public let expiresAt: Date

    /// Creates a token.
    public init(_ value: String, expiresAt: Date) {
        self.value = value
        self.expiresAt = expiresAt
    }

    public var description: String { "ServiceToken(<redacted>, expiresAt: \(expiresAt))" }
    public var debugDescription: String { description }
}
