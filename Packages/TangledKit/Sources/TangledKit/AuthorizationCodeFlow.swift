import CryptoKit
import Foundation

/// ATProto's OAuth sign-in for a public client: a pushed authorization request, PKCE and DPoP.
///
/// There's nothing to register. The client ID is the HTTPS URL of a public JSON document that
/// describes the app, and the redirect URI's scheme is that URL's host in reverse order.
///
/// 1. Call ``makeAuthorization(for:scopes:)`` with the user's ``Identity``.
/// 2. Open ``Authorization/url`` in the user's browser.
/// 3. Pass the URL the browser is redirected to, with the same ``Authorization``, to
///    ``exchange(callbackURL:authorization:)``.
///
/// See <https://atproto.com/specs/oauth>.
public struct AuthorizationCodeFlow: Sendable {
    /// The scopes Forge Inbox needs: the account's DID, and Tangled's notification methods.
    public static let notificationScopes = [atprotoScope] + NotificationMethod.allCases.map(\.scope)

    /// Required of every ATProto session. By itself it only identifies the user.
    private static let atprotoScope = "atproto"

    /// The URL of the app's client metadata document.
    public let clientID: String

    /// Where the browser returns, such as `com.example.app:/callback`.
    public let redirectURI: URL

    private let xrpc: XRPC
    private let nonces: DPoPNonces

    /// Creates a flow.
    ///
    /// - Parameter nonces: The nonces seen so far; pass the same ones each time to save requests.
    public init(clientID: String, redirectURI: URL, session: URLSession, nonces: DPoPNonces = DPoPNonces()) {
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.nonces = nonces
        xrpc = XRPC(session: session)
    }

    // MARK: - Sign-in

    /// Finds the server that signs this account in, and sends it the request to approve.
    ///
    /// - Throws: ``TangledError/oauth(_:)`` with ``OAuthError/unsupportedServer`` if the account's
    ///   server can't do this.
    public func makeAuthorization(for identity: Identity, scopes: [String] = notificationScopes) async throws -> Authorization {
        let server = try await authorizationServer(forPDS: identity.pdsURL)
        let key = DPoPKey()
        let verifier = Self.randomURLSafeString(byteCount: 32)
        let state = Self.randomURLSafeString(byteCount: 16)

        struct Body: Decodable { let request_uri: String }
        let data = try await post(to: server.pushedAuthorizationRequestEndpoint, key: key, form: [
            "client_id": clientID,
            "code_challenge": Self.codeChallenge(for: verifier),
            "code_challenge_method": "S256",
            "login_hint": identity.handle?.value ?? identity.did,
            "redirect_uri": redirectURI.absoluteString,
            "response_type": "code",
            "scope": scopes.joined(separator: " "),
            "state": state,
        ])
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { throw TangledError.invalidResponse }

        let url = server.authorizationEndpoint.appending(queryItems: [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "request_uri", value: body.request_uri),
        ])
        return Authorization(url: url, did: identity.did, state: state, server: server, codeVerifier: verifier, key: key)
    }

    /// Reads the code from the browser's redirect and exchanges it for a session.
    ///
    /// - Throws: ``TangledError/oauth(_:)`` with ``OAuthError/accessDenied`` if the user declined,
    ///   or ``OAuthError/invalidCallback`` if the redirect isn't for this authorization.
    public func exchange(callbackURL: URL, authorization: Authorization) async throws -> OAuthSession {
        let code = try Self.code(from: callbackURL, authorization: authorization)
        return try await requestSession(from: authorization.server, did: authorization.did, key: authorization.key, form: [
            "client_id": clientID,
            "code": code,
            "code_verifier": authorization.codeVerifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI.absoluteString,
        ])
    }

    // MARK: - Sessions

    /// Exchanges a session's refresh token for a new session.
    ///
    /// Save the result before using it, and never refresh the same session twice, even at the same
    /// time: servers end a session whose refresh token is reused.
    ///
    /// - Throws: ``TangledError/oauth(_:)`` with ``OAuthError/invalidGrant`` when the session ended;
    ///   sign in again.
    public func refresh(_ session: OAuthSession) async throws -> OAuthSession {
        guard let refreshToken = session.refreshToken else { throw TangledError.oauth(.invalidGrant) }
        let server = try await authorizationServer(issuer: session.issuer)
        return try await requestSession(from: server, did: session.did, key: session.key, form: [
            "client_id": clientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
        ])
    }

    /// Ends a session on the server. Does nothing if the server has no way to.
    public func revoke(_ session: OAuthSession) async throws {
        guard let endpoint = try await authorizationServer(issuer: session.issuer).revocationEndpoint else { return }
        _ = try await post(to: endpoint, key: session.key, form: ["client_id": clientID, "token": session.refreshToken ?? session.accessToken])
    }

    private func requestSession(from server: AuthorizationServer, did: String, key: DPoPKey, form: [String: String]) async throws -> OAuthSession {
        // Taken before the request, so expiry errs early rather than late.
        let requestedAt = Date.now
        let data = try await post(to: server.tokenEndpoint, key: key, form: form)
        guard let body = try? JSONDecoder().decode(TokenResponse.self, from: data) else { throw TangledError.invalidResponse }

        let scopes = body.scope?.split(separator: " ").map(String.init) ?? []
        // The spec requires all three checks. Without the first, a server could sign the user in
        // as someone else.
        guard body.sub == did, scopes.contains(Self.atprotoScope), body.tokenType.lowercased() == "dpop" else {
            throw TangledError.invalidResponse
        }
        return OAuthSession(did: did, issuer: server.issuer, accessToken: body.accessToken, refreshToken: body.refreshToken,
                            expiresAt: body.expiresIn.map { requestedAt.addingTimeInterval(TimeInterval($0)) }, scopes: scopes, key: key)
    }

    // MARK: - Discovery

    private func authorizationServer(forPDS pdsURL: URL) async throws -> AuthorizationServer {
        struct ProtectedResource: Decodable, Sendable { let authorization_servers: [String]? }
        let resource: ProtectedResource = try await metadata(at: pdsURL, name: "oauth-protected-resource")
        guard let servers = resource.authorization_servers, servers.count == 1, let issuer = AuthorizationServer.issuerURL(servers[0]) else {
            throw TangledError.oauth(.unsupportedServer)
        }
        return try await authorizationServer(issuer: issuer)
    }

    private func authorizationServer(issuer: URL) async throws -> AuthorizationServer {
        let server: AuthorizationServer = try await metadata(at: issuer, name: "oauth-authorization-server")
        // One server must not be able to pass itself off as another.
        guard server.issuer == issuer else { throw TangledError.invalidResponse }
        return server
    }

    private func metadata<Value: Decodable & Sendable>(at baseURL: URL, name: String) async throws -> Value {
        do {
            return try await xrpc.send(XRPC.request(baseURL.appending(path: ".well-known/\(name)"))).value
        } catch TangledError.unexpectedStatus(let metadata, _) where metadata.statusCode == 404 {
            throw TangledError.oauth(.unsupportedServer)
        }
    }

    // MARK: - Callback

    /// The authorization code in a redirect, after checking who it's from and any `error`.
    static func code(from callbackURL: URL, authorization: Authorization) throws -> String {
        let items = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        // Check these first so a forged redirect can't even report an error.
        guard value("state") == authorization.state,
              value("iss").flatMap(AuthorizationServer.issuerURL) == authorization.server.issuer
        else { throw TangledError.oauth(.invalidCallback) }
        if let error = value("error") {
            throw TangledError.oauth(OAuthError(rawValue: error) ?? .unknown)
        }
        guard let code = value("code"), !code.isEmpty else { throw TangledError.oauth(.invalidCallback) }
        return code
    }

    // MARK: - PKCE

    /// The S256 challenge for a verifier: base64url(SHA-256(verifier)), without padding.
    static func codeChallenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
    }

    private static func randomURLSafeString(byteCount: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64URLEncodedString()
    }

    // MARK: - Requests

    private func post(to url: URL, key: DPoPKey, form: [String: String]) async throws -> Data {
        var request = XRPC.request(url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncode(form)

        let (data, response) = try await xrpc.response(to: request, authorizer: DPoPAuthorizer(key: key, nonces: nonces))
        guard !(200..<300).contains(response.statusCode) else { return data }

        struct ErrorResponse: Decodable {
            let error: String
            let error_description: String?
        }
        let metadata = ResponseMetadata(response: response)
        let body = try? JSONDecoder().decode(ErrorResponse.self, from: data)
        if response.statusCode == 429 { throw TangledError.rateLimited(metadata) }
        // A server having trouble says nothing about the sign-in.
        if response.statusCode < 500, let error = body.flatMap({ OAuthError(rawValue: $0.error) }) { throw TangledError.oauth(error) }
        throw TangledError.unexpectedStatus(metadata, message: body?.error_description ?? body?.error)
    }

    private static func formEncode(_ form: [String: String]) -> Data {
        // Form bodies encode more than query strings do: "+" and "&" in values must be escaped.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let body = form.sorted { $0.key < $1.key }.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }
        return Data(body.joined(separator: "&").utf8)
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let tokenType: String
        let sub: String
        let scope: String?
        let expiresIn: Int?
        let refreshToken: String?

        enum CodingKeys: String, CodingKey {
            case sub, scope
            case accessToken = "access_token"
            case tokenType = "token_type"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
        }
    }
}

/// One sign-in attempt: the URL to open and what's needed to check and redeem the redirect.
///
/// The description leaves out its secrets.
public struct Authorization: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The authorization page to open in the browser. Servers only accept it for a few minutes.
    public let url: URL

    /// The account that must sign in.
    public let did: String

    /// A random value the redirect must echo, so a forged redirect is rejected.
    let state: String

    /// The server the redirect must name, which redeems the code.
    let server: AuthorizationServer

    /// The PKCE secret whose hash the server was sent.
    let codeVerifier: String

    /// The key the session will be bound to.
    let key: DPoPKey

    public var description: String { "Authorization(<redacted>)" }
    public var debugDescription: String { description }
}

/// The parts of an authorization server's metadata this Kit uses.
struct AuthorizationServer: Decodable, Sendable, Hashable {
    let issuer: URL
    let authorizationEndpoint: URL
    let tokenEndpoint: URL
    let pushedAuthorizationRequestEndpoint: URL
    let revocationEndpoint: URL?

    private enum CodingKeys: String, CodingKey {
        case issuer
        case authorizationEndpoint = "authorization_endpoint"
        case tokenEndpoint = "token_endpoint"
        case pushedAuthorizationRequestEndpoint = "pushed_authorization_request_endpoint"
        case revocationEndpoint = "revocation_endpoint"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let issuer = Self.issuerURL(try container.decode(String.self, forKey: .issuer)) else {
            throw DecodingError.dataCorruptedError(forKey: .issuer, in: container, debugDescription: "Expected an HTTPS origin")
        }
        self.issuer = issuer
        // Tokens and codes go to these, so none may be plain HTTP.
        func endpoint(_ key: CodingKeys) throws -> URL {
            let url = try container.decode(URL.self, forKey: key)
            guard url.scheme == "https", url.host() != nil else {
                throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "Expected an HTTPS URL")
            }
            return url
        }
        authorizationEndpoint = try endpoint(.authorizationEndpoint)
        tokenEndpoint = try endpoint(.tokenEndpoint)
        pushedAuthorizationRequestEndpoint = try endpoint(.pushedAuthorizationRequestEndpoint)
        revocationEndpoint = container.contains(.revocationEndpoint) ? try endpoint(.revocationEndpoint) : nil
    }

    /// Reads an issuer, which must be an HTTPS origin and nothing more.
    static func issuerURL(_ string: String) -> URL? {
        guard let components = URLComponents(string: string), components.scheme == "https", components.host?.isEmpty == false,
              components.path.isEmpty, components.query == nil, components.fragment == nil,
              components.user == nil, components.password == nil
        else { return nil }
        return components.url
    }
}
