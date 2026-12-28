import CryptoKit
import Foundation

/// The OAuth authorization code grant with PKCE, for a public client (no secret).
///
/// Gitea and Forgejo have no device flow. Register the application as a public
/// (non-confidential) client whose redirect URI is `http://127.0.0.1/`, which matches any port.
///
/// 1. Listen on a loopback port and call ``makeAuthorization(redirectURI:scopes:)``.
/// 2. Open ``Authorization/url`` in the user's browser.
/// 3. Pass the URL the browser is redirected to, with the same ``Authorization``, to
///    ``exchange(callbackURL:authorization:)``.
///
/// Tokens expire after an hour; call ``refresh(_:)`` to replace one.
public struct AuthorizationCodeFlow: Sendable {
    /// The scopes Forge Inbox needs: notifications, and the user's identity.
    ///
    /// Gitea 1.23 and later, and Forgejo, limit OAuth tokens to these.
    public static let notificationScopes = ["read:notification", "write:notification", "read:user"]

    /// The OAuth application's client ID.
    public let clientID: String

    /// The web root, such as `https://codeberg.org`.
    public let webURL: URL

    private let session: URLSession

    /// Creates a flow for an OAuth application.
    public init(clientID: String, webURL: URL, session: URLSession) {
        self.clientID = clientID
        self.webURL = webURL
        self.session = session
    }

    /// Builds the URL to open in the browser, with a fresh `state` and PKCE verifier.
    ///
    /// - Parameters:
    ///   - redirectURI: Where the browser returns, such as `http://127.0.0.1:52123/`.
    ///   - scopes: Scopes to request.
    public func makeAuthorization(redirectURI: URL, scopes: [String] = notificationScopes) -> Authorization {
        let verifier = Self.randomURLSafeString(byteCount: 32)
        let state = Self.randomURLSafeString(byteCount: 16)
        var components = URLComponents(url: webURL.appending(path: "login/oauth/authorize"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: Self.codeChallenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        return Authorization(url: components.url!, redirectURI: redirectURI, state: state, codeVerifier: verifier)
    }

    /// Reads the code from the browser's redirect and exchanges it for a token.
    ///
    /// - Throws: ``GiteaError/oauth(_:)`` with ``OAuthError/accessDenied`` if the user declined,
    ///   or ``OAuthError/invalidCallback`` if `state` doesn't match.
    public func exchange(callbackURL: URL, authorization: Authorization) async throws -> AccessToken {
        let code = try Self.code(from: callbackURL, authorization: authorization)
        let requestedAt = Date.now
        let (data, status) = try await post("login/oauth/access_token", form: [
            "client_id": clientID,
            "code": code,
            "code_verifier": authorization.codeVerifier,
            "grant_type": "authorization_code",
            "redirect_uri": authorization.redirectURI.absoluteString,
        ])
        guard (200..<300).contains(status) else { throw Self.error(from: data, status: status) }
        return try JSONDecoder().decode(TokenResponse.self, from: data).token(issuedAt: requestedAt)
    }

    /// Exchanges a token's refresh token for a new access token and refresh token.
    ///
    /// Save the returned token before using it; treat the old refresh token as spent.
    ///
    /// - Throws: ``GiteaError/oauth(_:)`` with ``OAuthError/invalidGrant`` when the refresh token
    ///   was already used, expired or was revoked; sign in again.
    public func refresh(_ token: AccessToken) async throws -> AccessToken {
        guard let refreshToken = token.refreshToken else { throw GiteaError.oauth(.invalidGrant) }
        let requestedAt = Date.now
        let (data, status) = try await post("login/oauth/access_token", form: [
            "client_id": clientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
        ])
        guard (200..<300).contains(status) else {
            let error = Self.error(from: data, status: status)
            // Gitea and Forgejo send unauthorized_client, not invalid_grant, for a refresh token
            // that was already used, expired or can't be read.
            if case .oauth(.unauthorizedClient, let message) = error {
                throw GiteaError.oauth(.invalidGrant, message: message)
            }
            throw error
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data).token(issuedAt: requestedAt)
    }

    // MARK: - Callback

    /// The authorization code in a redirect, after checking its `state` and any `error`.
    static func code(from callbackURL: URL, authorization: Authorization) throws -> String {
        let items = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        // Check state first so a forged redirect can't even report an error.
        guard value("state") == authorization.state else { throw GiteaError.oauth(.invalidCallback) }
        if let error = value("error") {
            throw GiteaError.oauth(OAuthError(rawValue: error) ?? .unknown)
        }
        guard let code = value("code"), !code.isEmpty else { throw GiteaError.oauth(.invalidCallback) }
        return code
    }

    // MARK: - PKCE

    /// The S256 challenge for a verifier: base64url(SHA-256(verifier)), without padding.
    static func codeChallenge(for verifier: String) -> String {
        base64URLEncoded(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func randomURLSafeString(byteCount: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return base64URLEncoded(Data(bytes))
    }

    static func base64URLEncoded(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: - Requests

    private func post(_ path: String, form: [String: String]) async throws -> (Data, Int) {
        var request = URLRequest(url: webURL.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncode(form)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GiteaError.invalidResponse }
        return (data, http.statusCode)
    }

    static func formEncode(_ form: [String: String]) -> Data {
        // Form bodies encode more than query strings do: "+" and "&" in values must be escaped.
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = form.sorted { $0.key < $1.key }.map { key, value in
            let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(key)=\(encoded)"
        }
        return Data(body.joined(separator: "&").utf8)
    }

    /// Maps an OAuth error body to ``GiteaError``, or a status error when there's no body.
    private static func error(from data: Data, status: Int) -> GiteaError {
        if let body = try? JSONDecoder().decode(ErrorResponse.self, from: data) {
            return .oauth(OAuthError(rawValue: body.error) ?? .unknown, message: body.errorDescription)
        }
        let response = HTTPURLResponse(url: URL(string: "about:blank")!, statusCode: status, httpVersion: nil, headerFields: nil)!
        let metadata = ResponseMetadata(response: response)
        if status == 429 { return .rateLimited(metadata) }
        return .unexpectedStatus(metadata, message: nil)
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let scope: String?
        let expiresIn: Int?
        let refreshToken: String?

        enum CodingKeys: String, CodingKey {
            case scope
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
        }

        /// - Parameter issuedAt: When the request was sent, so expiry errs early rather than late.
        func token(issuedAt: Date) -> AccessToken {
            AccessToken(
                accessToken,
                scopes: scope?.split(separator: " ").map(String.init) ?? [],
                expiresAt: expiresIn.map { issuedAt.addingTimeInterval(TimeInterval($0)) },
                refreshToken: refreshToken
            )
        }
    }

    private struct ErrorResponse: Decodable {
        let error: String
        let errorDescription: String?

        enum CodingKeys: String, CodingKey {
            case error
            case errorDescription = "error_description"
        }
    }
}

/// One sign-in attempt: the URL to open and what's needed to check and redeem the redirect.
public struct Authorization: Sendable, Hashable {
    /// The authorization page to open in the browser.
    public let url: URL

    /// Where the browser returns; the token request must repeat it.
    public let redirectURI: URL

    /// A random value the redirect must echo, so a forged redirect is rejected.
    public let state: String

    /// The PKCE secret whose hash was sent in ``url``. Never shown or logged.
    let codeVerifier: String
}
