import Foundation

/// Sends XRPC requests (ATProto's HTTP conventions) and maps failures to ``TangledError``.
struct XRPC: Sendable {
    let session: URLSession
    /// Whether requests carry a service token, so a `401` says nothing about the user's sign-in.
    var usesServiceTokens = false

    /// Builds a request for `method` on the service at `baseURL`.
    static func request(_ method: String, at baseURL: URL, query: [URLQueryItem] = []) -> URLRequest {
        var components = URLComponents(url: baseURL.appending(path: "xrpc/\(method)"), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        // URLComponents leaves "+" alone, which servers read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return request(components.url!)
    }

    static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    /// Builds a `POST` request, with a JSON body if given.
    static func post(_ method: String, at baseURL: URL, body: (any Encodable)? = nil) throws -> URLRequest {
        var request = request(method, at: baseURL)
        request.httpMethod = "POST"
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    func send<Value: Decodable & Sendable>(_ request: URLRequest, as type: Value.Type = Value.self,
                                              authorizer: (any RequestAuthorizer)? = nil) async throws -> Response<Value> {
        let (data, metadata) = try await perform(request, authorizer: authorizer)
        guard let value = try? Self.decoder.decode(Value.self, from: data) else { throw TangledError.invalidResponse }
        return Response(value: value, metadata: metadata)
    }

    /// Sends a request and returns its raw body if it succeeded.
    @discardableResult
    func perform(_ request: URLRequest, authorizer: (any RequestAuthorizer)? = nil) async throws -> (Data, ResponseMetadata) {
        let (data, http) = try await response(to: request, authorizer: authorizer)
        let metadata = ResponseMetadata(response: http)
        let body = try? Self.decoder.decode(ErrorBody.self, from: data)
        switch http.statusCode {
        case 200..<300:
            return (data, metadata)
        // An app password never needs a second factor, so only the main one asks for it.
        case 401 where body?.error == "AuthFactorTokenRequired":
            throw TangledError.mainPassword
        case 401 where usesServiceTokens:
            throw TangledError.forbidden(metadata, message: body?.message)
        case 401:
            throw TangledError.unauthorized(metadata)
        // PDSes report a spent or expired session as 400.
        case 400 where body?.error == "ExpiredToken" || body?.error == "InvalidToken":
            throw TangledError.unauthorized(metadata)
        case 403:
            throw TangledError.forbidden(metadata, message: body?.message)
        case 429:
            throw TangledError.rateLimited(metadata)
        default:
            throw TangledError.unexpectedStatus(metadata, message: body?.message ?? body?.error)
        }
    }

    /// Sends a request and returns the response whatever its status, after at most one retry that
    /// `authorizer` asks for.
    func response(to request: URLRequest, authorizer: (any RequestAuthorizer)?) async throws -> (Data, HTTPURLResponse) {
        var isRetry = false
        while true {
            var authorized = request
            try await authorizer?.authorize(&authorized)
            let (data, response) = try await session.data(for: authorized, delegate: RedirectBlocker())
            guard let http = response as? HTTPURLResponse else { throw TangledError.invalidResponse }

            let error = (try? Self.decoder.decode(ErrorBody.self, from: data))?.error
            // Asked even after a retry, since the authorizer also reads successful responses.
            let shouldRetry = authorizer?.shouldRetry(after: http, error: error) ?? false
            guard shouldRetry, !isRetry else { return (data, http) }
            isRetry = true
        }
    }

    private struct ErrorBody: Decodable {
        let error: String?
        let message: String?
    }

    /// Decodes RFC 3339 dates with or without fractional seconds.
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = try? Date(string, strategy: .iso8601) { return date }
            if let date = try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected an RFC 3339 date, got \(string)")
        }
        return decoder
    }()
}

/// Stops redirects, so passwords and tokens only ever go to the host they were meant for.
private final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
