import CryptoKit
import Foundation

/// The private key an OAuth session is bound to. The description is redacted.
///
/// Every request signs a proof with it (DPoP, RFC 9449), so a stolen token is useless without the
/// key. Make a new one for each sign-in and never sync it to another device.
public struct DPoPKey: Sendable, Hashable, Codable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The private key's bytes, to store in the Keychain.
    public let rawRepresentation: Data

    private let key: P256.Signing.PrivateKey

    /// Creates a random key.
    public init() {
        key = P256.Signing.PrivateKey()
        rawRepresentation = key.rawRepresentation
    }

    /// Restores a stored key.
    public init(rawRepresentation: Data) throws {
        key = try P256.Signing.PrivateKey(rawRepresentation: rawRepresentation)
        self.rawRepresentation = rawRepresentation
    }

    public init(from decoder: any Decoder) throws {
        try self.init(rawRepresentation: decoder.singleValueContainer().decode(Data.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawRepresentation)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.rawRepresentation == rhs.rawRepresentation }
    public func hash(into hasher: inout Hasher) { hasher.combine(rawRepresentation) }

    public var description: String { "DPoPKey(<redacted>)" }
    public var debugDescription: String { description }

    /// Signs a proof for one request.
    ///
    /// - Parameters:
    ///   - nonce: The server's latest nonce, if it sent one.
    ///   - accessToken: The token sent with the request, or `nil` for the authorization server.
    func proof(method: String, url: URL, nonce: String?, accessToken: String?, now: Date = .now) throws -> String {
        let point = key.publicKey.rawRepresentation
        let header = Header(jwk: .init(x: point.prefix(32).base64URLEncodedString(), y: point.suffix(32).base64URLEncodedString()))

        // The proof covers the address without its query or fragment.
        var target = URLComponents(url: url, resolvingAgainstBaseURL: false)
        target?.percentEncodedQuery = nil
        target?.percentEncodedFragment = nil
        let claims = Claims(jti: UUID().uuidString, htm: method, htu: target?.string ?? url.absoluteString, iat: Int(now.timeIntervalSince1970),
                            nonce: nonce, ath: accessToken.map { Data(SHA256.hash(data: Data($0.utf8))).base64URLEncodedString() })

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let input = try "\(encoder.encode(header).base64URLEncodedString()).\(encoder.encode(claims).base64URLEncodedString())"
        let signature = try key.signature(for: Data(input.utf8))
        return "\(input).\(signature.rawRepresentation.base64URLEncodedString())"
    }

    private struct Header: Encodable {
        struct JWK: Encodable {
            let kty = "EC"
            let crv = "P-256"
            let x: String
            let y: String
        }

        let typ = "dpop+jwt"
        let alg = "ES256"
        let jwk: JWK
    }

    private struct Claims: Encodable {
        let jti: String
        let htm: String
        let htu: String
        let iat: Int
        let nonce: String?
        let ath: String?
    }
}

/// The latest DPoP nonce from each server, which the next proof for that server must include.
///
/// The user's PDS and its authorization server can be different hosts with their own nonces.
/// Losing these only costs an extra request, so keep them in memory.
public final class DPoPNonces: @unchecked Sendable {
    // Guarded by `lock`.
    private var nonces: [String: String] = [:]
    private let lock = NSLock()

    /// Creates an empty set.
    public init() {}

    subscript(url: URL?) -> String? {
        get { Self.origin(of: url).flatMap { origin in lock.withLock { nonces[origin] } } }
        set {
            guard let origin = Self.origin(of: url) else { return }
            lock.withLock { nonces[origin] = newValue }
        }
    }

    private static func origin(of url: URL?) -> String? {
        guard let url, let scheme = url.scheme, let host = url.host() else { return nil }
        return "\(scheme)://\(host.lowercased()):\(url.port ?? 443)"
    }
}

/// Signs each request with an OAuth session's key, and retries once when the server wants a
/// newer nonce.
public struct DPoPAuthorizer: RequestAuthorizer {
    private let key: DPoPKey
    private let accessToken: String?
    private let nonces: DPoPNonces

    /// Creates an authorizer for requests to the user's PDS.
    ///
    /// - Parameter nonces: The nonces seen so far; pass the same ones each time to save requests.
    public init(_ session: OAuthSession, nonces: DPoPNonces) {
        self.init(key: session.key, accessToken: session.accessToken, nonces: nonces)
    }

    /// Creates an authorizer. Leave out `accessToken` for requests to the authorization server.
    init(key: DPoPKey, accessToken: String? = nil, nonces: DPoPNonces) {
        self.key = key
        self.accessToken = accessToken
        self.nonces = nonces
    }

    public func authorize(_ request: inout URLRequest) throws {
        guard let url = request.url else { throw URLError(.badURL) }
        let proof = try key.proof(method: request.httpMethod ?? "GET", url: url, nonce: nonces[url], accessToken: accessToken)
        request.setValue(proof, forHTTPHeaderField: "DPoP")
        if let accessToken {
            request.setValue("DPoP \(accessToken)", forHTTPHeaderField: "Authorization")
        }
    }

    public func shouldRetry(after response: HTTPURLResponse, error: String?) -> Bool {
        guard let nonce = response.value(forHTTPHeaderField: "DPoP-Nonce") else { return false }
        // Successful responses carry new nonces too, before the old one expires.
        nonces[response.url] = nonce

        // Authorization servers answer 400 with the error in the body; PDSes answer 401 and may
        // only name it in the header.
        guard [400, 401].contains(response.statusCode) else { return false }
        return error == "use_dpop_nonce"
            || response.value(forHTTPHeaderField: "WWW-Authenticate")?.contains("use_dpop_nonce") == true
    }
}

extension Data {
    /// Base64 for URLs and JWTs, without padding.
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
