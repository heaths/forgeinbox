import Foundation

/// A client for the GitHub REST API, starting with notifications.
///
/// The client holds no tokens, timers or caches. Pass a token with each call, and keep
/// any ``ConditionalRequestState`` yourself.
public struct GitHubClient: Sendable {
    /// The public GitHub API.
    public static let defaultBaseURL = URL(string: "https://api.github.com")!

    /// The REST API version sent with every request.
    public static let apiVersion = "2026-03-10"

    /// The API root, such as `https://api.github.com` or `https://ghe.example.com/api/v3`.
    public let baseURL: URL

    private let session: URLSession

    /// Creates a client.
    ///
    /// - Parameters:
    ///   - baseURL: The API root. Use `https://<host>/api/v3` for GitHub Enterprise Server.
    ///   - session: The session to send requests with. Disable its URL cache so a `304`
    ///     reaches the caller instead of being replaced by a cached `200`.
    public init(baseURL: URL = defaultBaseURL, session: URLSession) {
        self.baseURL = baseURL
        self.session = session
    }

    // MARK: - Users

    /// Fetches the user the token belongs to (`GET /user`).
    ///
    /// Use it after sign-in to learn the account's login and ID.
    public func authenticatedUser(token: AccessToken) async throws -> User {
        let response: Response<User> = try await send(request(url(for: "user"), token: token))
        return try response.requireContent()
    }

    // MARK: - Notifications

    /// Lists the user's notification threads (`GET /notifications`).
    ///
    /// - Parameters:
    ///   - token: The user's token, with the `notifications` scope.
    ///   - options: Filters and paging.
    ///   - conditions: Validators from a previous response, if its threads are still held.
    /// - Returns: The threads, or ``Conditional/notModified`` if nothing changed.
    public func notifications(
        token: AccessToken,
        options: NotificationListOptions = .init(),
        conditions: ConditionalRequestState = .init()
    ) async throws -> Response<[NotificationThread]> {
        var components = URLComponents(url: url(for: "notifications"), resolvingAgainstBaseURL: false)!
        components.queryItems = options.queryItems
        return try await notifications(at: components.url!, token: token, conditions: conditions)
    }

    /// Fetches a page of notification threads by URL, such as ``ResponseMetadata/nextPageURL``.
    public func notifications(
        at url: URL,
        token: AccessToken,
        conditions: ConditionalRequestState = .init()
    ) async throws -> Response<[NotificationThread]> {
        try await send(request(url, token: token), conditions: conditions)
    }

    /// Fetches one notification thread (`GET /notifications/threads/{id}`).
    public func thread(id: String, token: AccessToken) async throws -> NotificationThread {
        let response: Response<NotificationThread> = try await send(
            request(url(for: "notifications/threads/\(id)"), token: token)
        )
        return try response.requireContent()
    }

    /// Marks one thread read (`PATCH /notifications/threads/{id}`).
    public func markThreadRead(id: String, token: AccessToken) async throws {
        try await sendWithoutContent(request(url(for: "notifications/threads/\(id)"), method: "PATCH", token: token))
    }

    /// Marks one thread done, removing it from the inbox (`DELETE /notifications/threads/{id}`).
    public func markThreadDone(id: String, token: AccessToken) async throws {
        try await sendWithoutContent(request(url(for: "notifications/threads/\(id)"), method: "DELETE", token: token))
    }

    /// Marks all notifications read up to a time (`PUT /notifications`).
    ///
    /// - Parameter lastReadAt: Threads updated after this stay unread. Pass the newest
    ///   update time the user has seen so items that arrived since aren't hidden.
    public func markAllRead(lastReadAt: Date, token: AccessToken) async throws {
        var request = request(url(for: "notifications"), method: "PUT", token: token)
        request.httpBody = try Self.lastReadBody(lastReadAt)
        try await sendWithoutContent(request)
    }

    /// Marks one repository's notifications read up to a time
    /// (`PUT /repos/{owner}/{repo}/notifications`).
    public func markRepositoryRead(owner: String, repo: String, lastReadAt: Date, token: AccessToken) async throws {
        var request = request(url(for: "repos/\(owner)/\(repo)/notifications"), method: "PUT", token: token)
        request.httpBody = try Self.lastReadBody(lastReadAt)
        try await sendWithoutContent(request)
    }

    /// Fetches the issue or pull request a notification points to, for its state and author.
    ///
    /// - Parameter url: The subject's ``NotificationSubject/url``.
    public func subjectDetails(at url: URL, token: AccessToken) async throws -> SubjectDetails {
        let response: Response<SubjectDetails> = try await send(request(url, token: token))
        return try response.requireContent()
    }

    /// Fetches the release a notification points to, for its tag-based web URL and author.
    ///
    /// - Parameter url: The subject's ``NotificationSubject/url``.
    public func release(at url: URL, token: AccessToken) async throws -> Release {
        let response: Response<Release> = try await send(request(url, token: token))
        return try response.requireContent()
    }

    // MARK: - Requests

    /// The web root that matches an API root: `api.github.com` → `github.com`,
    /// `<host>/api/v3` → `<host>`. Use it for ``DeviceFlow``.
    public static func webURL(forAPIBaseURL apiURL: URL) -> URL {
        guard var components = URLComponents(url: apiURL, resolvingAgainstBaseURL: false) else { return apiURL }
        if let host = components.host, host.hasPrefix("api.") {
            components.host = String(host.dropFirst("api.".count))
        }
        if components.path.hasSuffix("/api/v3") || components.path.hasSuffix("/api/v3/") {
            components.path = ""
        }
        return components.url ?? apiURL
    }

    private func url(for path: String) -> URL {
        baseURL.appending(path: path)
    }

    private func request(_ url: URL, method: String = "GET", token: AccessToken) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        // Belt and braces with the caller's session: never answer from a local cache.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    private func send<Value: Decodable & Sendable>(
        _ request: URLRequest,
        conditions: ConditionalRequestState = .init()
    ) async throws -> Response<Value> {
        var request = request
        conditions.apply(to: &request)

        let (data, metadata) = try await perform(request, conditions: conditions)
        if metadata.statusCode == 304 {
            return Response(content: .notModified, metadata: metadata)
        }
        let value = try Self.decoder.decode(Value.self, from: data)
        return Response(content: .modified(value), metadata: metadata)
    }

    @discardableResult
    private func sendWithoutContent(_ request: URLRequest) async throws -> ResponseMetadata {
        var request = request
        if request.httpBody != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return try await perform(request, conditions: .init()).1
    }

    /// Sends a request and maps failure statuses to ``GitHubError``.
    private func perform(
        _ request: URLRequest,
        conditions: ConditionalRequestState
    ) async throws -> (Data, ResponseMetadata) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.invalidResponse }

        let metadata = ResponseMetadata(response: http, previous: conditions)
        switch http.statusCode {
        case 200..<300, 304:
            return (data, metadata)
        case 401:
            throw GitHubError.unauthorized(metadata)
        // GitHub signals rate limits with 429, or with 403 when no requests remain.
        case 429:
            throw GitHubError.rateLimited(metadata)
        case 403 where metadata.rateLimit?.remaining == 0 || metadata.retryAfter != nil:
            throw GitHubError.rateLimited(metadata)
        default:
            let message = (try? Self.decoder.decode(ErrorBody.self, from: data))?.message
            throw GitHubError.unexpectedStatus(metadata, message: message)
        }
    }

    // MARK: - Coding

    private struct ErrorBody: Decodable {
        let message: String?
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private static func lastReadBody(_ date: Date) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(["last_read_at": date])
    }
}

private extension Response {
    /// The content, or an error when a non-conditional request somehow returned `304`.
    func requireContent() throws -> Value {
        guard case .modified(let value) = content else { throw GitHubError.invalidResponse }
        return value
    }
}

/// Query options for ``GitHubClient/notifications(token:options:conditions:)``.
public struct NotificationListOptions: Sendable, Hashable {
    /// Include read notifications.
    public var all: Bool

    /// Only notifications where the user is directly participating or mentioned.
    public var participating: Bool

    /// Only notifications updated after this time.
    public var since: Date?

    /// Only notifications updated before this time.
    public var before: Date?

    /// Results per page, up to 50.
    public var perPage: Int?

    /// Creates options. The defaults list unread notifications.
    public init(all: Bool = false, participating: Bool = false, since: Date? = nil, before: Date? = nil, perPage: Int? = nil) {
        self.all = all
        self.participating = participating
        self.since = since
        self.before = before
        self.perPage = perPage
    }

    var queryItems: [URLQueryItem]? {
        var items: [URLQueryItem] = []
        if all { items.append(URLQueryItem(name: "all", value: "true")) }
        if participating { items.append(URLQueryItem(name: "participating", value: "true")) }
        if let since { items.append(URLQueryItem(name: "since", value: since.ISO8601Format())) }
        if let before { items.append(URLQueryItem(name: "before", value: before.ISO8601Format())) }
        if let perPage { items.append(URLQueryItem(name: "per_page", value: String(perPage))) }
        // Returning nil instead of [] avoids a dangling "?" on the URL.
        return items.isEmpty ? nil : items
    }
}
