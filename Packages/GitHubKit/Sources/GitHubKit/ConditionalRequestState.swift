import Foundation

/// Validators for one GitHub request, used to make polling conditional.
///
/// Hold one value per account in memory, next to the data it describes. Never persist it:
/// a validator without its data would turn a `304 Not Modified` into lost items.
public struct ConditionalRequestState: Sendable, Hashable {
    /// The `Last-Modified` value from the last `200` response.
    public var lastModified: String?

    /// The `ETag` value from the last `200` response.
    public var etag: String?

    /// Creates a state, empty by default so the first request is unconditional.
    public init(lastModified: String? = nil, etag: String? = nil) {
        self.lastModified = lastModified
        self.etag = etag
    }

    /// Whether there are no validators to send.
    public var isEmpty: Bool { lastModified == nil && etag == nil }

    /// Adds `If-Modified-Since` and `If-None-Match` headers for any validators held.
    public func apply(to request: inout URLRequest) {
        if let lastModified {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
    }

    /// Reads new validators from a response.
    ///
    /// A `304` keeps the current validators, since the data they describe is unchanged.
    public mutating func update(from response: HTTPURLResponse) {
        guard response.statusCode != 304 else { return }

        // Replace both together so a header the server stopped sending doesn't linger.
        lastModified = response.value(forHTTPHeaderField: "Last-Modified")
        etag = response.value(forHTTPHeaderField: "ETag")
    }
}
