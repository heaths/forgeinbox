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

/// Retry and pagination values read from a Gitea or Forgejo response.
///
/// Neither documents rate-limit headers; limits, when an instance has them, usually come
/// from a reverse proxy that answers `429` with `Retry-After`.
public struct ResponseMetadata: Sendable, Hashable {
    /// The HTTP status code.
    public let statusCode: Int

    /// Validators to send with the next request for the same resource.
    public let conditions: ConditionalRequestState

    /// The wait requested by `Retry-After`, if present.
    public let retryAfter: Duration?

    /// The next page, from the `Link` header.
    public let nextPageURL: URL?

    /// The number of items across all pages, from `X-Total-Count`.
    public let totalCount: Int?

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
        nextPageURL = response.value(forHTTPHeaderField: "Link").flatMap { Self.parseLinks($0)["next"] }
        totalCount = response.value(forHTTPHeaderField: "X-Total-Count").flatMap(Int.init)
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
