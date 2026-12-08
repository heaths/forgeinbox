import Foundation

/// The result of a conditional request.
public enum Conditional<Value: Sendable>: Sendable {
    /// The server returned new content.
    case modified(Value)

    /// The server returned `304 Not Modified`; keep what you have.
    case notModified
}

/// A decoded response body plus the HTTP metadata a poller needs.
public struct Response<Value: Sendable>: Sendable {
    /// The response content, or ``Conditional/notModified``.
    public let content: Conditional<Value>

    /// Headers that affect when and how to poll next.
    public let metadata: ResponseMetadata
}

/// Rate-limit, retry and pagination values read from a GitLab response.
public struct ResponseMetadata: Sendable, Hashable {
    /// The HTTP status code.
    public let statusCode: Int

    /// Validators to send with the next request for the same resource.
    public let conditions: ConditionalRequestState

    /// The wait requested by `Retry-After`, if present.
    public let retryAfter: Duration?

    /// Rate-limit values, if present. Some of GitLab's limits don't send them.
    public let rateLimit: RateLimit?

    /// The next page, from the `Link` header or else `x-next-page`.
    public let nextPageURL: URL?

    /// When the server produced the response, from the `Date` header.
    public let date: Date?

    /// Reads metadata from a response.
    ///
    /// - Parameters:
    ///   - response: The HTTP response.
    ///   - previous: The validators sent with the request, kept on a `304`.
    ///   - now: The current time, used to resolve date-valued headers.
    public init(response: HTTPURLResponse, previous: ConditionalRequestState = .init(), now: Date = .now) {
        statusCode = response.statusCode

        var conditions = previous
        conditions.update(from: response)
        self.conditions = conditions

        retryAfter = response.value(forHTTPHeaderField: "Retry-After")
            .flatMap { Self.parseRetryAfter($0, now: now) }
        rateLimit = RateLimit(response: response)
        nextPageURL = response.value(forHTTPHeaderField: "Link").flatMap { Self.parseLinks($0)["next"] }
            ?? Self.nextPageURL(from: response)
        date = response.value(forHTTPHeaderField: "Date")
            .flatMap { Self.httpDateFormatter.date(from: $0) }
    }

    /// Parses `Retry-After`, which is either delta-seconds or an HTTP date.
    static func parseRetryAfter(_ value: String, now: Date) -> Duration? {
        if let seconds = Int(value.trimmingCharacters(in: .whitespaces)) {
            return .seconds(max(seconds, 0))
        }
        guard let date = httpDateFormatter.date(from: value) else { return nil }
        return .seconds(max(date.timeIntervalSince(now), 0))
    }

    /// Parses an RFC 8288 `Link` header into a map of `rel` to URL.
    static func parseLinks(_ value: String) -> [String: URL] {
        var links: [String: URL] = [:]
        for part in value.split(separator: ",") {
            // Each part is "<url>; param; param..." where one param is rel="name".
            let fields = part.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let target = fields.first,
                  target.hasPrefix("<"), target.hasSuffix(">"),
                  let url = URL(string: String(target.dropFirst().dropLast()))
            else { continue }

            for field in fields.dropFirst() where field.hasPrefix("rel=") {
                let rel = field.dropFirst("rel=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                for name in rel.split(separator: " ") {
                    links[String(name)] = url
                }
            }
        }
        return links
    }

    /// Builds the next page's URL from `x-next-page`, which is empty on the last page.
    ///
    /// GitLab omits `Link` when a response is too large to count, but still sends this.
    static func nextPageURL(from response: HTTPURLResponse) -> URL? {
        guard let page = response.value(forHTTPHeaderField: "x-next-page"), Int(page) != nil,
              let url = response.url,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        var query = (components.queryItems ?? []).filter { $0.name != "page" }
        query.append(URLQueryItem(name: "page", value: page))
        components.queryItems = query
        return components.url
    }

    // IMF-fixdate, e.g. "Wed, 21 Oct 2015 07:28:00 GMT". The POSIX locale stops user
    // settings from changing how month and day names are parsed.
    private static let httpDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter
    }()
}

/// GitLab's `RateLimit-*` headers.
public struct RateLimit: Sendable, Hashable {
    /// Requests allowed per window (`RateLimit-Limit`).
    public let limit: Int

    /// Requests left in this window (`RateLimit-Remaining`).
    public let remaining: Int

    /// Requests made in this window (`RateLimit-Observed`).
    public let observed: Int?

    /// When the window resets (`RateLimit-Reset`).
    public let reset: Date

    /// Reads rate-limit headers, or returns `nil` if the required ones are missing.
    public init?(response: HTTPURLResponse) {
        guard let limit = response.value(forHTTPHeaderField: "RateLimit-Limit").flatMap(Int.init),
              let remaining = response.value(forHTTPHeaderField: "RateLimit-Remaining").flatMap(Int.init),
              let reset = response.value(forHTTPHeaderField: "RateLimit-Reset").flatMap(TimeInterval.init)
        else { return nil }

        self.limit = limit
        self.remaining = remaining
        self.observed = response.value(forHTTPHeaderField: "RateLimit-Observed").flatMap(Int.init)
        self.reset = Date(timeIntervalSince1970: reset)
    }
}
