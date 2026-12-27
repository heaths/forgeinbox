import Foundation

/// A decoded response body plus the HTTP metadata a poller needs.
///
/// Tangled's services send no validators, so there's no "not modified" case.
public struct Response<Value: Sendable>: Sendable {
    /// The decoded body.
    public let value: Value

    /// Headers that affect when to poll next.
    public let metadata: ResponseMetadata
}

/// Retry values read from a response.
public struct ResponseMetadata: Sendable, Hashable {
    /// The HTTP status code.
    public let statusCode: Int

    /// The wait the server asked for: `Retry-After`, or on a `429` the time until
    /// `RateLimit-Reset`, which PDSes send instead.
    public let retryAfter: Duration?

    /// Reads metadata from a response.
    ///
    /// - Parameter now: The current time, used to resolve dates in headers.
    public init(response: HTTPURLResponse, now: Date = .now) {
        statusCode = response.statusCode
        if let value = response.value(forHTTPHeaderField: "Retry-After"), let wait = Self.parseRetryAfter(value, now: now) {
            retryAfter = wait
        } else if response.statusCode == 429,
                  let reset = response.value(forHTTPHeaderField: "RateLimit-Reset").flatMap(TimeInterval.init) {
            // Seconds since 1970, or by the IETF draft a number of seconds to wait.
            let wait = reset > 1_000_000_000 ? reset - now.timeIntervalSince1970 : reset
            retryAfter = .seconds(max(wait, 0))
        } else {
            retryAfter = nil
        }
    }

    /// Parses `Retry-After`, which is either delta-seconds or an HTTP date.
    static func parseRetryAfter(_ value: String, now: Date) -> Duration? {
        if let seconds = Int(value.trimmingCharacters(in: .whitespaces)) {
            return .seconds(max(seconds, 0))
        }
        guard let date = httpDateFormatter.date(from: value) else { return nil }
        return .seconds(max(date.timeIntervalSince(now), 0))
    }

    // The POSIX locale stops user settings from changing how month and day names are parsed.
    private static let httpDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter
    }()
}
