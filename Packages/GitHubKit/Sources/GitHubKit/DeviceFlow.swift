import Foundation

/// The OAuth device flow, which needs no client secret or redirect.
///
/// 1. Call ``requestCode(scopes:)`` and show ``DeviceCode/userCode`` to the user.
/// 2. Open ``DeviceCode/verificationURL`` so they can enter it.
/// 3. Call ``waitForToken(_:)``, or ``exchange(_:)`` on your own schedule.
///
/// The device flow must be enabled in the OAuth app's settings. If the app uses expiring
/// tokens, keep them working with ``refresh(_:)``.
public struct DeviceFlow: Sendable {
    /// GitHub's web root, where OAuth endpoints live.
    public static let defaultWebURL = URL(string: "https://github.com")!

    /// The OAuth app's client ID.
    public let clientID: String

    /// The web root, such as `https://github.com` or a GitHub Enterprise Server host.
    public let webURL: URL

    private let session: URLSession
    private let now: @Sendable () -> Date

    /// Creates a device flow for an OAuth app.
    ///
    /// - Parameter now: The clock used to turn token lifetimes into expiry dates. Tests pass a fixed one.
    public init(clientID: String, webURL: URL = defaultWebURL, session: URLSession, now: @escaping @Sendable () -> Date = { .now }) {
        self.clientID = clientID
        self.webURL = webURL
        self.session = session
        self.now = now
    }

    /// Starts the flow (`POST /login/device/code`).
    ///
    /// - Parameter scopes: Scopes to request. Inbox apps need only `notifications`.
    public func requestCode(scopes: [String] = ["notifications"]) async throws -> DeviceCode {
        try await post("login/device/code", form: [
            "client_id": clientID,
            "scope": scopes.joined(separator: " "),
        ])
    }

    /// Checks once whether the user has authorized the code.
    ///
    /// - Returns: A token, or a value telling you to keep waiting.
    /// - Throws: ``GitHubError/deviceFlow(_:)`` when the flow can't finish.
    public func exchange(_ code: DeviceCode) async throws -> DeviceTokenResult {
        let response: TokenResponse = try await post("login/oauth/access_token", form: [
            "client_id": clientID,
            "device_code": code.deviceCode,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
        ])

        if let token = response.token(issuedAt: now()) {
            return .authorized(token)
        }

        // GitHub answers 200 with an "error" field while the flow is still in progress.
        switch response.error {
        case "authorization_pending":
            return .pending
        case "slow_down":
            // GitHub sends the new, longer interval to use from now on.
            return .slowDown(newInterval: .seconds(response.interval ?? Int(code.interval.components.seconds) + 5))
        case let error?:
            throw GitHubError.deviceFlow(DeviceFlowError(rawValue: error) ?? .unknown)
        case nil:
            throw GitHubError.deviceFlow(.unknown)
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

    // MARK: - Refresh

    /// Gets a new token with an expiring token's refresh token.
    ///
    /// Refresh tokens are single use: once this succeeds, both the old token and its refresh
    /// token stop working, so store the result before anything else uses the old one, and
    /// never refresh the same token twice at once. Device-flow tokens need no client secret.
    /// - Throws: ``GitHubError/deviceFlow(_:)`` with ``DeviceFlowError/badRefreshToken``
    ///   when the refresh token is expired or already used; the user must sign in again.
    public func refresh(_ token: AccessToken) async throws -> AccessToken {
        guard let refreshToken = token.refreshToken else {
            throw GitHubError.deviceFlow(.badRefreshToken)
        }
        let response: TokenResponse = try await post("login/oauth/access_token", form: [
            "client_id": clientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
        ])

        if let refreshed = response.token(issuedAt: now()) {
            // A refresh keeps the original scopes, but GitHub may send them back empty.
            return refreshed.scopes.isEmpty
                ? AccessToken(refreshed.value, scopes: token.scopes, expiresAt: refreshed.expiresAt,
                              refreshToken: refreshed.refreshToken, refreshTokenExpiresAt: refreshed.refreshTokenExpiresAt)
                : refreshed
        }
        throw GitHubError.deviceFlow(response.error.flatMap(DeviceFlowError.init(rawValue:)) ?? .unknown)
    }

    // MARK: - Requests

    private func post<Value: Decodable>(_ path: String, form: [String: String]) async throws -> Value {
        var request = URLRequest(url: webURL.appending(path: path))
        request.httpMethod = "POST"
        // Without this, GitHub returns form-encoded text instead of JSON.
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncode(form)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw GitHubError.unexpectedStatus(ResponseMetadata(response: http), message: nil)
        }
        return try JSONDecoder().decode(Value.self, from: data)
    }

    static func formEncode(_ form: [String: String]) -> Data {
        // URLComponents does the percent-encoding; sort keys so the body is deterministic.
        var components = URLComponents()
        components.queryItems = form.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return Data((components.percentEncodedQuery ?? "").utf8)
    }

    private struct TokenResponse: Decodable {
        let accessToken: String?
        let scope: String?
        let error: String?
        let interval: Int?
        // Present only when the app uses expiring tokens.
        let expiresIn: Int?
        let refreshToken: String?
        let refreshTokenExpiresIn: Int?

        enum CodingKeys: String, CodingKey {
            case scope, error, interval
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
            case refreshTokenExpiresIn = "refresh_token_expires_in"
        }

        /// The token, with lifetimes turned into dates relative to when it was issued.
        func token(issuedAt date: Date) -> AccessToken? {
            guard let accessToken else { return nil }
            return AccessToken(
                accessToken,
                scopes: scope?.split(separator: ",").map(String.init).filter { !$0.isEmpty } ?? [],
                expiresAt: expiresIn.map { date.addingTimeInterval(TimeInterval($0)) },
                refreshToken: refreshToken,
                refreshTokenExpiresAt: refreshTokenExpiresIn.map { date.addingTimeInterval(TimeInterval($0)) }
            )
        }
    }
}

/// A device code to show to the user while waiting for authorization.
public struct DeviceCode: Decodable, Sendable, Hashable {
    /// The code exchanged for a token. Not shown to the user.
    public let deviceCode: String

    /// The short code the user types at ``verificationURL``.
    public let userCode: String

    /// Where the user enters the code, normally `https://github.com/login/device`.
    public let verificationURL: URL

    /// How long the codes stay valid, normally 15 minutes.
    public let expiresIn: Duration

    /// The minimum wait between ``DeviceFlow/exchange(_:)`` calls.
    public let interval: Duration

    enum CodingKeys: String, CodingKey {
        case interval
        case deviceCode = "device_code"
        case userCode = "user_code"
        case verificationURL = "verification_uri"
        case expiresIn = "expires_in"
    }

    public init(from decoder: any Decoder) throws {
        // A custom init because the JSON has seconds as integers, and we want Durations.
        let container = try decoder.container(keyedBy: CodingKeys.self)
        deviceCode = try container.decode(String.self, forKey: .deviceCode)
        userCode = try container.decode(String.self, forKey: .userCode)
        verificationURL = try container.decode(URL.self, forKey: .verificationURL)
        expiresIn = .seconds(try container.decode(Int.self, forKey: .expiresIn))
        interval = .seconds(try container.decode(Int.self, forKey: .interval))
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
