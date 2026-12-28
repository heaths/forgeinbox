import Foundation

/// Adds credentials to a request to a PDS.
///
/// Every authenticated PDS request goes through this, so how it's authorized can change without
/// touching the callers.
public protocol RequestAuthorizer: Sendable {
    /// Adds credentials to `request`.
    func authorize(_ request: inout URLRequest) async throws

    /// Reads what the server sent back, and returns whether to authorize the request again and
    /// send it once more.
    ///
    /// - Parameter error: The error code in the response's body, if any.
    func shouldRetry(after response: HTTPURLResponse, error: String?) -> Bool
}

extension RequestAuthorizer {
    public func shouldRetry(after response: HTTPURLResponse, error: String?) -> Bool { false }
}

/// Sends a session's access token as a bearer token.
public struct BearerAuthorizer: RequestAuthorizer {
    private let token: String

    /// Creates an authorizer from a session's access token.
    public init(_ session: Session) {
        token = session.accessToken
    }

    init(token: String) {
        self.token = token
    }

    public func authorize(_ request: inout URLRequest) {
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
}

/// A client for the user's personal data server (PDS), which signs them in and vouches for them
/// to other services. It holds no tokens; the caller keeps the ``Session``.
public struct PDSClient: Sendable {
    /// The PDS root, from ``Identity/pdsURL``.
    public let baseURL: URL

    private let xrpc: XRPC

    /// Creates a client.
    ///
    /// - Parameter session: The session to send requests with.
    public init(baseURL: URL, session: URLSession) {
        self.baseURL = baseURL
        xrpc = XRPC(session: session)
    }

    // MARK: - Sessions

    /// Signs in with an app password.
    ///
    /// Servers limit how often this can be called, so keep the session and refresh it.
    /// - Throws: ``TangledError/mainPassword`` if it's the main password; that session is ended first.
    public func createSession(did: String, appPassword: String) async throws -> Session {
        let request = try XRPC.post("com.atproto.server.createSession", at: baseURL, body: ["identifier": did, "password": appPassword])
        let session = try await xrpc.send(request, as: SessionBody.self).value.session
        guard session.did == did else { throw TangledError.invalidResponse }
        if session.usesMainPassword {
            try? await deleteSession(session)
            throw TangledError.mainPassword
        }
        return session
    }

    /// Exchanges a session's refresh token for a new session. The old one stops working.
    public func refreshSession(_ session: Session) async throws -> Session {
        var request = try XRPC.post("com.atproto.server.refreshSession", at: baseURL)
        BearerAuthorizer(token: session.refreshToken).authorize(&request)
        let refreshed = try await xrpc.send(request, as: SessionBody.self).value.session
        guard refreshed.did == session.did else { throw TangledError.invalidResponse }
        return refreshed
    }

    /// Ends a session.
    public func deleteSession(_ session: Session) async throws {
        var request = try XRPC.post("com.atproto.server.deleteSession", at: baseURL)
        BearerAuthorizer(token: session.refreshToken).authorize(&request)
        try await xrpc.perform(request)
    }

    // MARK: - Service tokens

    /// Gets a token that lets the user call one method of Tangled's notification service.
    ///
    /// - Parameter lifetime: How long the token should last. Servers allow up to an hour; staying
    ///   well under that leaves room for this device's clock being off.
    public func serviceToken(
        for method: NotificationMethod,
        lifetime: Duration = .seconds(30 * 60),
        authorizer: any RequestAuthorizer
    ) async throws -> ServiceToken {
        struct Body: Decodable, Sendable { let token: String }
        let expiresAt = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 + TimeInterval(lifetime.components.seconds)).rounded(.down))
        let request = XRPC.request("com.atproto.server.getServiceAuth", at: baseURL, query: [
            URLQueryItem(name: "aud", value: TangledClient.notificationsAudience),
            URLQueryItem(name: "lxm", value: method.rawValue),
            URLQueryItem(name: "exp", value: String(Int(expiresAt.timeIntervalSince1970))),
        ])
        return ServiceToken(try await xrpc.send(request, as: Body.self, authorizer: authorizer).value.token, expiresAt: expiresAt)
    }

    private struct SessionBody: Decodable, Sendable {
        let did: String
        let accessJwt: String
        let refreshJwt: String

        var session: Session { Session(did: did, accessToken: accessJwt, refreshToken: refreshJwt) }
    }
}
