import Foundation

/// A client for the Gitea and Forgejo REST API (v1), starting with notifications.
///
/// Gitea, Forgejo and Codeberg (which runs Forgejo) serve the same `/api/v1/notifications`
/// API. The client holds no tokens, timers or caches. Pass a token with each call, and keep
/// any ``ConditionalRequestState`` yourself.
public struct GiteaClient: Sendable {
    /// Gitea's own hosted instance.
    public static let giteaComBaseURL = URL(string: "https://gitea.com/api/v1")!

    /// Codeberg, a Forgejo instance.
    public static let codebergBaseURL = URL(string: "https://codeberg.org/api/v1")!

    /// The API root, such as `https://codeberg.org/api/v1`.
    public let baseURL: URL

    private let session: URLSession

    /// Creates a client.
    ///
    /// - Parameters:
    ///   - baseURL: The API root, `https://<host>/api/v1`.
    ///   - session: The session to send requests with. Disable its URL cache so a `304`
    ///     reaches the caller instead of being replaced by a cached `200`.
    public init(baseURL: URL, session: URLSession) {
        self.baseURL = baseURL
        self.session = session
    }

    /// The instance's web root, used to resolve relative URLs and for OAuth.
    public var webURL: URL { Self.webURL(forAPIBaseURL: baseURL) }

    // MARK: - Server

    /// Tells Gitea from Forgejo.
    ///
    /// Forgejo serves `GET /api/forgejo/v1/version`; Gitea answers it with `404`.
    public func flavor(token: AccessToken? = nil) async throws -> ServerFlavor {
        var request = URLRequest(url: webURL.appending(path: "api/forgejo/v1/version"))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GiteaError.invalidResponse }
        return (200..<300).contains(http.statusCode) ? .forgejo : .gitea
    }

    // MARK: - Users

    /// Fetches the user the token belongs to (`GET /user`).
    ///
    /// Use it after sign-in to learn the account's login and ID. Scoped tokens need `read:user`.
    public func currentUser(token: AccessToken) async throws -> User {
        let response: Response<User> = try await send(request(url(for: "user"), token: token))
        var user = try response.requireContent()
        user.avatarURL = user.avatarURL.map(resolve)
        return user
    }

    // MARK: - Notifications

    /// Counts unread notifications (`GET /notifications/new`), a cheap check before listing.
    public func unreadCount(token: AccessToken) async throws -> Int {
        let response: Response<NotificationCount> = try await send(request(url(for: "notifications/new"), token: token))
        return try response.requireContent().new
    }

    /// Lists notification threads (`GET /notifications`); unread and pinned ones unless
    /// `options` says otherwise.
    ///
    /// - Parameters:
    ///   - token: The user's token; scoped tokens need `read:notification`.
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

    /// Fetches a page of threads by URL, such as ``ResponseMetadata/nextPageURL``.
    public func notifications(
        at url: URL,
        token: AccessToken,
        conditions: ConditionalRequestState = .init()
    ) async throws -> Response<[NotificationThread]> {
        let response: Response<[NotificationThread]> = try await send(request(url, token: token), conditions: conditions)
        guard case .modified(let threads) = response.content else { return response }
        let resolved = threads.map { thread in
            var thread = thread
            thread.repository.owner.avatarURL = thread.repository.owner.avatarURL.map(resolve)
            return thread
        }
        return Response(content: .modified(resolved), metadata: response.metadata)
    }

    /// Marks one thread read (`PATCH /notifications/threads/{id}`). Scoped tokens need
    /// `write:notification`.
    public func markThreadRead(id: Int, token: AccessToken) async throws {
        var components = URLComponents(url: url(for: "notifications/threads/\(id)"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "to-status", value: NotificationStatus.read.rawValue)]
        try await sendWithoutContent(request(components.url!, method: "PATCH", token: token))
    }

    /// Marks unread threads last updated before `lastReadAt` read (`PUT /notifications`).
    ///
    /// Threads that changed after `lastReadAt`, which the user hasn't seen, stay unread.
    public func markAllRead(lastReadAt: Date, token: AccessToken) async throws {
        try await markRead(at: url(for: "notifications"), lastReadAt: lastReadAt, token: token)
    }

    /// Marks one repository's unread threads last updated before `lastReadAt` read
    /// (`PUT /repos/{owner}/{repo}/notifications`).
    public func markRepositoryRead(owner: String, repo: String, lastReadAt: Date, token: AccessToken) async throws {
        try await markRead(at: url(for: "repos/\(owner)/\(repo)/notifications"), lastReadAt: lastReadAt, token: token)
    }

    private func markRead(at url: URL, lastReadAt: Date, token: AccessToken) async throws {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "last_read_at", value: Self.formatDate(lastReadAt)),
            URLQueryItem(name: "to-status", value: NotificationStatus.read.rawValue),
        ]
        try await sendWithoutContent(request(components.url!, method: "PUT", token: token))
    }

    // MARK: - URLs

    /// The web root that matches an API root: `<host>/api/v1` → `<host>`.
    public static func webURL(forAPIBaseURL apiURL: URL) -> URL {
        guard var components = URLComponents(url: apiURL, resolvingAgainstBaseURL: false) else { return apiURL }
        var path = components.path
        if path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/api/v1") { path.removeLast("/api/v1".count) }
        components.path = path
        return components.url ?? apiURL
    }

    /// The API root for a web root: `<host>` or `<host>/git` → `<host>/api/v1`.
    public static func apiBaseURL(forWebURL webURL: URL) -> URL {
        webURL.appending(path: "api/v1")
    }

    /// Makes a URL absolute against the instance, in case an avatar URL is relative.
    func resolve(_ url: URL) -> URL {
        guard url.scheme == nil else { return url }
        // Keep any sub-path ("/git") the instance is served under.
        let root = webURL.absoluteString.hasSuffix("/") ? webURL : URL(string: webURL.absoluteString + "/")!
        let relative = url.relativeString.hasPrefix("/") ? String(url.relativeString.dropFirst()) : url.relativeString
        return URL(string: relative, relativeTo: root)?.absoluteURL ?? url
    }

    // MARK: - Requests

    private func url(for path: String) -> URL {
        baseURL.appending(path: path)
    }

    private func request(_ url: URL, method: String = "GET", token: AccessToken) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        // Gitea and Forgejo accept access tokens and OAuth tokens with either "token" or "Bearer".
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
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
        try await perform(request, conditions: .init()).1
    }

    /// Sends a request and maps failure statuses to ``GiteaError``.
    private func perform(
        _ request: URLRequest,
        conditions: ConditionalRequestState
    ) async throws -> (Data, ResponseMetadata) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GiteaError.invalidResponse }

        let metadata = ResponseMetadata(response: http, previous: conditions)
        let message = { (try? Self.decoder.decode(ErrorBody.self, from: data))?.message }
        switch http.statusCode {
        // Mark-read calls answer 205 Reset Content.
        case 200..<300, 304:
            return (data, metadata)
        case 401:
            throw GiteaError.unauthorized(metadata)
        case 403:
            throw GiteaError.forbidden(metadata, message: message())
        case 429:
            throw GiteaError.rateLimited(metadata)
        default:
            throw GiteaError.unexpectedStatus(metadata, message: message())
        }
    }

    // MARK: - Coding

    /// The API's error body, `{"message": ..., "url": ...}`.
    private struct ErrorBody: Decodable {
        let message: String?
    }

    private struct NotificationCount: Decodable, Sendable {
        let new: Int
    }

    /// A decoder for Gitea's JSON, whose RFC 3339 dates may carry an offset or fractional seconds.
    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = try? Date(string, strategy: .iso8601) {
                return date
            }
            if let date = try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected an RFC 3339 date, got \(string)")
        }
        return decoder
    }()

    /// Formats a date for query parameters such as `since` and `last_read_at`.
    static func formatDate(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}

private extension Response {
    /// The content, or an error when a non-conditional request somehow returned `304`.
    func requireContent() throws -> Value {
        guard case .modified(let value) = content else { throw GiteaError.invalidResponse }
        return value
    }
}

/// Query options for ``GiteaClient/notifications(token:options:conditions:)``.
public struct NotificationListOptions: Sendable, Hashable {
    /// Only threads with these statuses; the server returns unread and pinned ones when empty.
    public var statusTypes: [NotificationStatus]

    /// Only threads about these kinds of subject.
    public var subjectTypes: [SubjectType]

    /// Only threads updated after this time.
    public var since: Date?

    /// Only threads updated before this time.
    public var before: Date?

    /// Results per page. Instances cap it, often at 50.
    public var limit: Int?

    /// Creates options. The defaults list unread and pinned threads.
    public init(statusTypes: [NotificationStatus] = [], subjectTypes: [SubjectType] = [], since: Date? = nil, before: Date? = nil, limit: Int? = nil) {
        self.statusTypes = statusTypes
        self.subjectTypes = subjectTypes
        self.since = since
        self.before = before
        self.limit = limit
    }

    var queryItems: [URLQueryItem]? {
        var items: [URLQueryItem] = []
        items += statusTypes.map { URLQueryItem(name: "status-types", value: $0.rawValue) }
        items += subjectTypes.map { URLQueryItem(name: "subject-type", value: $0.rawValue) }
        if let since { items.append(URLQueryItem(name: "since", value: GiteaClient.formatDate(since))) }
        if let before { items.append(URLQueryItem(name: "before", value: GiteaClient.formatDate(before))) }
        if let limit { items.append(URLQueryItem(name: "limit", value: String(limit))) }
        // Returning nil instead of [] avoids a dangling "?" on the URL.
        return items.isEmpty ? nil : items
    }
}
