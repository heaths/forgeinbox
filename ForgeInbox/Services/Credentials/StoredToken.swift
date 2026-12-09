import Foundation

/// What the Keychain holds for one account: an access token, plus its refresh token and expiry
/// when it came from an OAuth app that expires tokens.
///
/// Tokens that don't expire are stored as the plain token value, the format earlier versions
/// used; refreshable ones are stored as JSON so the access and refresh tokens always sync
/// together as one Keychain item.
nonisolated struct StoredToken: Codable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The secret sent in the `Authorization` header.
    var accessToken: String

    /// The single-use token that gets a new access token, if any.
    var refreshToken: String?

    /// When ``accessToken`` stops working, or `nil` if it doesn't expire.
    var expiresAt: Date?

    init(accessToken: String, refreshToken: String? = nil, expiresAt: Date? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    /// Reads a stored value: JSON written by ``storageString``, or else a plain token.
    init(storageString: String) {
        if storageString.hasPrefix("{"),
           let decoded = try? Self.decoder.decode(StoredToken.self, from: Data(storageString.utf8)) {
            self = decoded
        } else {
            self.init(accessToken: storageString)
        }
    }

    /// The value to save in the Keychain.
    var storageString: String {
        guard refreshToken != nil || expiresAt != nil,
              let data = try? Self.encoder.encode(self)
        else { return accessToken }
        return String(decoding: data, as: UTF8.self)
    }

    /// Whether the access token expires within `leeway` of `date`, so it should be refreshed first.
    func needsRefresh(at date: Date, leeway: Duration = .seconds(60)) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSince(date) <= TimeInterval(leeway.components.seconds)
    }

    var description: String {
        "StoredToken(<redacted>, expiresAt: \(expiresAt.map(String.init(describing:)) ?? "never"), refreshable: \(refreshToken != nil))"
    }

    var debugDescription: String { description }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
