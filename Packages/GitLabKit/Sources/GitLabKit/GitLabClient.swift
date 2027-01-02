import Foundation

/// A client for the GitLab REST API (v4), starting with to-dos.
///
/// The client holds no tokens, timers or caches. Pass a token with each call, and keep
/// any ``ConditionalRequestState`` yourself.
public struct GitLabClient: Sendable {
    /// The API root on GitLab.com.
    public static let defaultBaseURL = URL(string: "https://gitlab.com/api/v4")!

    /// The API root, such as `https://gitlab.com/api/v4` or `https://gitlab.example.com/api/v4`.
    public let baseURL: URL

    private let session: URLSession

    /// Creates a client.
    ///
    /// - Parameters:
    ///   - baseURL: The API root. Use `https://<host>/api/v4` for a self-managed instance.
    ///   - session: The session to send requests with. Disable its URL cache so a `304`
    ///     reaches the caller instead of being replaced by a cached `200`.
    public init(baseURL: URL = defaultBaseURL, session: URLSession) {
        self.baseURL = baseURL
        self.session = session
    }

    /// The instance's web root, used to resolve relative URLs such as uploaded avatars.
    public var webURL: URL { Self.webURL(forAPIBaseURL: baseURL) }

    // MARK: - Users

    /// Fetches the user the token belongs to (`GET /user`).
    ///
    /// Use it after sign-in to learn the account's username and ID. Needs `read_user` or `read_api`.
    public func currentUser(token: AccessToken) async throws -> User {
        let response: Response<User> = try await send(request(url(for: "user"), token: token))
        var user = try response.requireContent()
        user.avatarURL = user.avatarURL.map(resolve)
        return user
    }

    // MARK: - To-dos

    /// Lists the user's to-dos (`GET /todos`); pending ones unless `options` says otherwise.
    ///
    /// - Parameters:
    ///   - token: The user's token, with `read_api` or `api`.
    ///   - options: Filters and paging.
    ///   - conditions: Validators from a previous response, if its to-dos are still held.
    /// - Returns: The to-dos, or ``Conditional/notModified`` if nothing changed.
    public func todos(
        token: AccessToken,
        options: TodoListOptions = .init(),
        conditions: ConditionalRequestState = .init()
    ) async throws -> Response<[Todo]> {
        var components = URLComponents(url: url(for: "todos"), resolvingAgainstBaseURL: false)!
        components.queryItems = options.queryItems
        return try await todos(at: components.url!, token: token, conditions: conditions)
    }

    /// Fetches a page of to-dos by URL, such as ``ResponseMetadata/nextPageURL``.
    public func todos(
        at url: URL,
        token: AccessToken,
        conditions: ConditionalRequestState = .init()
    ) async throws -> Response<[Todo]> {
        let response: Response<[Todo]> = try await send(request(url, token: token), conditions: conditions)
        guard case .modified(let todos) = response.content else { return response }
        let resolved = todos.map { todo in
            var todo = todo
            if let avatarURL = todo.author?.avatarURL {
                todo.author?.avatarURL = resolve(avatarURL)
            }
            return todo
        }
        return Response(content: .modified(resolved), metadata: response.metadata)
    }

    /// Marks one to-do done (`POST /todos/{id}/mark_as_done`). Needs the `api` scope.
    public func markTodoDone(id: Int, token: AccessToken) async throws {
        try await sendWithoutContent(request(url(for: "todos/\(id)/mark_as_done"), method: "POST", token: token))
    }

    /// Marks every pending to-do done (`POST /todos/mark_as_done`). Needs the `api` scope.
    ///
    /// This includes to-dos created after your last list, which you haven't shown the user.
    public func markAllTodosDone(token: AccessToken) async throws {
        try await sendWithoutContent(request(url(for: "todos/mark_as_done"), method: "POST", token: token))
    }

    // MARK: - Issues

    /// Lists the merge requests that close an issue when merged
    /// (`GET /projects/{id}/issues/{iid}/closed_by`).
    ///
    /// GitLab lists them whether or not they've merged yet, so check each one's
    /// ``MergeRequest/state``. Needs `read_api` or `api`.
    public func mergeRequestsClosingIssue(projectID: Int, issueIID: Int, token: AccessToken) async throws -> [MergeRequest] {
        var components = URLComponents(url: url(for: "projects/\(projectID)/issues/\(issueIID)/closed_by"),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "per_page", value: "100")]
        let response: Response<[MergeRequest]> = try await send(request(components.url!, token: token))
        return try response.requireContent()
    }

    // MARK: - Projects

    /// Fetches who can see a project (`GET /projects/{id}`), which to-dos leave out.
    ///
    /// Needs `read_api` or `api`.
    public func projectVisibility(projectID: Int, token: AccessToken) async throws -> ProjectVisibility {
        let response: Response<ProjectDetails> = try await send(request(url(for: "projects/\(projectID)"), token: token))
        return try response.requireContent().visibility
    }

    /// The only field read from a full project.
    private struct ProjectDetails: Decodable, Sendable {
        let visibility: ProjectVisibility
    }

    // MARK: - URLs

    /// The web root that matches an API root: `<host>/api/v4` → `<host>`.
    public static func webURL(forAPIBaseURL apiURL: URL) -> URL {
        guard var components = URLComponents(url: apiURL, resolvingAgainstBaseURL: false) else { return apiURL }
        var path = components.path
        if path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/api/v4") { path.removeLast("/api/v4".count) }
        components.path = path
        return components.url ?? apiURL
    }

    /// The API root for a web root: `<host>` or `<host>/gitlab` → `<host>/api/v4`.
    public static func apiBaseURL(forWebURL webURL: URL) -> URL {
        webURL.appending(path: "api/v4")
    }

    /// Makes a URL absolute against the instance, since self-managed avatars are often relative.
    func resolve(_ url: URL) -> URL {
        guard url.scheme == nil else { return url }
        // Keep any relative-URL-root path ("/gitlab") the instance is served under.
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
        // GitLab accepts personal, project, group and OAuth tokens as bearer tokens.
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

    /// Sends a request and maps failure statuses to ``GitLabError``.
    private func perform(
        _ request: URLRequest,
        conditions: ConditionalRequestState
    ) async throws -> (Data, ResponseMetadata) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitLabError.invalidResponse }

        let metadata = ResponseMetadata(response: http, previous: conditions)
        switch http.statusCode {
        case 200..<300, 304:
            return (data, metadata)
        case 401:
            throw GitLabError.unauthorized(metadata)
        case 429:
            throw GitLabError.rateLimited(metadata)
        default:
            let body = try? Self.decoder.decode(ErrorBody.self, from: data)
            if http.statusCode == 403, body?.error == "insufficient_scope" {
                throw GitLabError.insufficientScope(metadata, scope: body?.scope)
            }
            throw GitLabError.unexpectedStatus(metadata, message: body?.message ?? body?.errorDescription ?? body?.error)
        }
    }

    // MARK: - Coding

    /// GitLab's error bodies: `{"message": ...}` from the API, or OAuth-style
    /// `{"error", "error_description", "scope"}` for token problems.
    private struct ErrorBody: Decodable {
        let message: String?
        let error: String?
        let errorDescription: String?
        let scope: String?

        enum CodingKeys: String, CodingKey {
            case message, error, scope
            case errorDescription = "error_description"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            // "message" is sometimes an object of field errors rather than a string.
            message = try? container.decodeIfPresent(String.self, forKey: .message)
            error = try? container.decodeIfPresent(String.self, forKey: .error)
            errorDescription = try? container.decodeIfPresent(String.self, forKey: .errorDescription)
            scope = try? container.decodeIfPresent(String.self, forKey: .scope)
        }
    }

    /// A decoder for GitLab's JSON, whose ISO 8601 dates usually carry milliseconds
    /// ("2026-12-01T10:00:00.123Z").
    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
                return date
            }
            if let date = try? Date(string, strategy: .iso8601) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected an ISO 8601 date, got \(string)")
        }
        return decoder
    }()
}

private extension Response {
    /// The content, or an error when a non-conditional request somehow returned `304`.
    func requireContent() throws -> Value {
        guard case .modified(let value) = content else { throw GitLabError.invalidResponse }
        return value
    }
}

/// Query options for ``GitLabClient/todos(token:options:conditions:)``.
public struct TodoListOptions: Sendable, Hashable {
    /// Only to-dos in this state; GitLab returns pending ones when `nil`.
    public var state: TodoState?

    /// Only to-dos created by this action.
    public var action: TodoAction?

    /// Only to-dos about this kind of target.
    public var type: TargetType?

    /// Only to-dos in this project.
    public var projectID: Int?

    /// Results per page, up to 100.
    public var perPage: Int?

    /// Creates options. The defaults list pending to-dos.
    public init(state: TodoState? = nil, action: TodoAction? = nil, type: TargetType? = nil, projectID: Int? = nil, perPage: Int? = nil) {
        self.state = state
        self.action = action
        self.type = type
        self.projectID = projectID
        self.perPage = perPage
    }

    var queryItems: [URLQueryItem]? {
        var items: [URLQueryItem] = []
        if let state { items.append(URLQueryItem(name: "state", value: state.rawValue)) }
        if let action { items.append(URLQueryItem(name: "action", value: action.rawValue)) }
        if let type { items.append(URLQueryItem(name: "type", value: type.rawValue)) }
        if let projectID { items.append(URLQueryItem(name: "project_id", value: String(projectID))) }
        if let perPage { items.append(URLQueryItem(name: "per_page", value: String(perPage))) }
        // Returning nil instead of [] avoids a dangling "?" on the URL.
        return items.isEmpty ? nil : items
    }
}
