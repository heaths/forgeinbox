import Foundation

/// The OAuth device authorization grant, which needs no client secret or redirect.
///
/// 1. Call ``requestCode(scopes:)`` and show ``DeviceCode/userCode`` to the user.
/// 2. Open ``DeviceCode/verificationURL`` so they can enter it.
/// 3. Call ``waitForToken(_:)``, or ``exchange(_:)`` on your own schedule.
///
/// The OAuth application must be non-confidential. GitLab 17.9 and later support this grant
/// by default. Tokens expire after two hours; call ``refresh(_:)`` to replace one.
public struct DeviceFlow: Sendable {
    /// GitLab.com's web root, where OAuth endpoints live.
    public static let defaultWebURL = URL(string: "https://gitlab.com")!

    /// The OAuth application's client ID (GitLab calls it the application ID).
    public let clientID: String

    /// The web root, such as `https://gitlab.com` or a self-managed instance.
    public let webURL: URL

    private let session: URLSession

    /// Creates a device flow for an OAuth application.
    public init(clientID: String, webURL: URL = defaultWebURL, session: URLSession) {
        self.clientID = clientID
        self.webURL = webURL
        self.session = session
    }

    /// Starts the flow (`POST /oauth/authorize_device`).
    ///
    /// - Parameter scopes: Scopes to request. Marking to-dos done needs `api`.
    public func requestCode(scopes: [String] = ["api"]) async throws -> DeviceCode {
        let (data, metadata) = try await post("oauth/authorize_device", form: [
            "client_id": clientID,
            "scope": scopes.joined(separator: " "),
        ])
        guard (200..<300).contains(metadata.statusCode) else { throw Self.error(from: data, metadata: metadata) }
        return try JSONDecoder().decode(DeviceCode.self, from: data)
    }

    /// Checks once whether the user has authorized the code.
    ///
    /// - Returns: A token, or a value telling you to keep waiting.
    /// - Throws: ``GitLabError/oauth(_:)`` when the flow can't finish.
    public func exchange(_ code: DeviceCode) async throws -> DeviceTokenResult {
        let requestedAt = Date.now
        let (data, metadata) = try await post("oauth/token", form: [
            "client_id": clientID,
            "device_code": code.deviceCode,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
        ])
        if (200..<300).contains(metadata.statusCode) {
            return .authorized(try JSONDecoder().decode(TokenResponse.self, from: data).token(issuedAt: requestedAt))
        }

        // Per RFC 8628, "still waiting" arrives as a 400 with an error code.
        switch (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error {
        case "authorization_pending":
            return .pending
        case "slow_down":
            // GitLab sends no new interval; RFC 8628 says to add five seconds.
            return .slowDown(newInterval: code.interval + .seconds(5))
        default:
            throw Self.error(from: data, metadata: metadata)
        }
    }

    /// Polls ``exchange(_:)`` at the required interval until the user authorizes or the code expires.
    ///
    /// Cancel the calling task to stop waiting.
    public func waitForToken(_ code: DeviceCode) async throws -> AccessToken {
        var interval = code.interval
        while true {
            // Task.sleep throws CancellationError if the task is cancelled, ending the loop.
            try await Task.sleep(for: interval)
            switch try await exchange(code) {
            case .authorized(let token):
                return token
            case .pending:
                continue
            case .slowDown(let newInterval):
                interval = newInterval
            }
        }
    }

    /// Exchanges a token's refresh token for a new access token and refresh token.
    ///
    /// Refresh tokens are single use: save the returned token before using it, because
    /// `token`'s refresh token no longer works.
    ///
    /// - Throws: ``GitLabError/oauth(_:)`` with ``OAuthError/invalidGrant`` when the refresh token
    ///   was already used or revoked; sign in again.
    public func refresh(_ token: AccessToken) async throws -> AccessToken {
        guard let refreshToken = token.refreshToken else { throw GitLabError.oauth(.invalidGrant) }
        let requestedAt = Date.now
        let (data, metadata) = try await post("oauth/token", form: [
            "client_id": clientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
        ])
        guard (200..<300).contains(metadata.statusCode) else { throw Self.error(from: data, metadata: metadata) }
        return try JSONDecoder().decode(TokenResponse.self, from: data).token(issuedAt: requestedAt)
    }

    // MARK: - Requests

    private func post(_ path: String, form: [String: String]) async throws -> (Data, ResponseMetadata) {
        var request = URLRequest(url: webURL.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncode(form)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitLabError.invalidResponse }
        return (data, ResponseMetadata(response: http))
    }

    static func formEncode(_ form: [String: String]) -> Data {
        // URLComponents does the percent-encoding; sort keys so the body is deterministic.
        var components = URLComponents()
        components.queryItems = form.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return Data((components.percentEncodedQuery ?? "").utf8)
    }

    /// Maps an OAuth error body to ``GitLabError``, or a status error when there's no body.
    private static func error(from data: Data, metadata: ResponseMetadata) -> GitLabError {
        if let body = try? JSONDecoder().decode(ErrorResponse.self, from: data) {
            return .oauth(OAuthError(rawValue: body.error) ?? .unknown)
        }
        if metadata.statusCode == 429 { return .rateLimited(metadata) }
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
    }
}

/// A device code to show to the user while waiting for authorization.
public struct DeviceCode: Decodable, Sendable, Hashable {
    /// The code exchanged for a token. Not shown to the user.
    public let deviceCode: String

    /// The short code the user types at ``verificationURL``.
    public let userCode: String

    /// Where the user enters the code, such as `https://gitlab.com/oauth/device`.
    public let verificationURL: URL

    /// ``verificationURL`` with the code filled in, when the server provides it.
    public let verificationURLComplete: URL?

    /// How long the codes stay valid.
    public let expiresIn: Duration

    /// The minimum wait between ``DeviceFlow/exchange(_:)`` calls.
    public let interval: Duration

    enum CodingKeys: String, CodingKey {
        case interval
        case deviceCode = "device_code"
        case userCode = "user_code"
        case verificationURL = "verification_uri"
        case verificationURLComplete = "verification_uri_complete"
        case expiresIn = "expires_in"
    }

    public init(from decoder: any Decoder) throws {
        // A custom init because the JSON has seconds as integers, and we want Durations.
        let container = try decoder.container(keyedBy: CodingKeys.self)
        deviceCode = try container.decode(String.self, forKey: .deviceCode)
        userCode = try container.decode(String.self, forKey: .userCode)
        verificationURL = try container.decode(URL.self, forKey: .verificationURL)
        verificationURLComplete = try container.decodeIfPresent(URL.self, forKey: .verificationURLComplete)
        expiresIn = .seconds(try container.decode(Int.self, forKey: .expiresIn))
        // RFC 8628 makes the interval optional, defaulting to five seconds.
        interval = .seconds(try container.decodeIfPresent(Int.self, forKey: .interval) ?? 5)
    }
}

/// The outcome of one ``DeviceFlow/exchange(_:)`` call.
public enum DeviceTokenResult: Sendable, Hashable {
    /// The user authorized the app.
    case authorized(AccessToken)

    /// The user hasn't finished yet. Try again after the current interval.
    case pending

    /// Polling was too fast. Use the new interval from now on.
    case slowDown(newInterval: Duration)
}
