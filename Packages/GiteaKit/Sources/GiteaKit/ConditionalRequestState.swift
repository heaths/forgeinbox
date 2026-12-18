import Foundation

/// Validators for one request, used to make polling conditional.
///
/// Gitea and Forgejo don't document `ETag` or `Last-Modified` for notifications, but a
/// reverse proxy in front of an instance may add them. When a response carries one, it's sent
/// back so the server can answer `304`. Hold one value per account in memory, next to the data
/// it describes, and never persist it.
public struct ConditionalRequestState: Sendable, Hashable {
    /// The `ETag` value from the last `200` response.
    public var etag: String?

    /// The `Last-Modified` value from the last `200` response.
    public var lastModified: String?

    /// Creates a state, empty by default so the first request is unconditional.
    public init(etag: String? = nil, lastModified: String? = nil) {
        self.etag = etag
        self.lastModified = lastModified
    }

    /// Whether there are no validators to send.
    public var isEmpty: Bool { etag == nil && lastModified == nil }

    /// Adds `If-None-Match` and `If-Modified-Since` headers for the validators held.
    public func apply(to request: inout URLRequest) {
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let lastModified {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }
    }

    /// Reads new validators from a response.
    ///
    /// A `304` keeps the current validators, since the data they describe is unchanged.
    public mutating func update(from response: HTTPURLResponse) {
        guard response.statusCode != 304 else { return }
        etag = response.value(forHTTPHeaderField: "ETag")
        lastModified = response.value(forHTTPHeaderField: "Last-Modified")
    }
}
