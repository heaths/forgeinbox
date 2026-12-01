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

/// Polling, rate-limit and pagination values read from a GitHub response.
public struct ResponseMetadata: Sendable, Hashable {
    /// The HTTP status code.
    public let statusCode: Int

    /// Validators to send with the next request for the same resource.
    public let conditions: ConditionalRequestState

    /// The minimum wait before polling again, from `X-Poll-Interval`.
    public let pollInterval: Duration?

    /// The wait requested by `Retry-After`, if present.
    public let retryAfter: Duration?

    /// Primary rate-limit values, if present.
    public let rateLimit: RateLimit?

    /// The `next` link from the `Link` header, if there are more pages.
    public let nextPageURL: URL?

    /// When the server produced the response, from the `Date` header.
    ///
    /// Use it instead of the local clock for values the server compares, such as `last_read_at`.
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

        pollInterval = response.value(forHTTPHeaderField: "X-Poll-Interval")
            .flatMap(Int.init)
            .map { .seconds($0) }
        retryAfter = response.value(forHTTPHeaderField: "Retry-After")
            .flatMap { Self.parseRetryAfter($0, now: now) }
        rateLimit = RateLimit(response: response)
        nextPageURL = response.value(forHTTPHeaderField: "Link")
            .flatMap { Self.parseLinks($0)["next"] }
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
    ///
    /// For example `<https://api.github.com/notifications?page=2>; rel="next"`.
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
                // A rel can hold several space-separated names.
                for name in rel.split(separator: " ") {
                    links[String(name)] = url
                }
            }
        }
        return links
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

/// GitHub's primary rate-limit headers.
public struct RateLimit: Sendable, Hashable {
    /// Requests allowed per window (`x-ratelimit-limit`).
    public let limit: Int

    /// Requests left in this window (`x-ratelimit-remaining`).
    public let remaining: Int

    /// Requests used in this window (`x-ratelimit-used`).
    public let used: Int?

    /// When the window resets (`x-ratelimit-reset`).
    public let reset: Date

    /// The rate-limit bucket, such as `core` (`x-ratelimit-resource`).
    public let resource: String?

    /// Reads rate-limit headers, or returns `nil` if the required ones are missing.
    public init?(response: HTTPURLResponse) {
        guard let limit = response.value(forHTTPHeaderField: "x-ratelimit-limit").flatMap(Int.init),
              let remaining = response.value(forHTTPHeaderField: "x-ratelimit-remaining").flatMap(Int.init),
              let reset = response.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(TimeInterval.init)
        else { return nil }

        self.limit = limit
        self.remaining = remaining
        self.used = response.value(forHTTPHeaderField: "x-ratelimit-used").flatMap(Int.init)
        self.reset = Date(timeIntervalSince1970: reset)
        self.resource = response.value(forHTTPHeaderField: "x-ratelimit-resource")
    }
}
