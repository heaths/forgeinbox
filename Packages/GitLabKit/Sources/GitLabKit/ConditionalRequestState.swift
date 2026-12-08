import Foundation

/// Validators for one GitLab request, used to make polling conditional.
///
/// GitLab doesn't document conditional requests for its REST API, but it sends a weak `ETag`
/// for to-dos and answers `304` when it's sent back. Hold one value per account in memory, next to the data it
/// describes. Never persist it: a validator without its data would turn a `304` into lost items.
public struct ConditionalRequestState: Sendable, Hashable {
    /// The `ETag` value from the last `200` response.
    public var etag: String?

    /// Creates a state, empty by default so the first request is unconditional.
    public init(etag: String? = nil) {
        self.etag = etag
    }

    /// Whether there are no validators to send.
    public var isEmpty: Bool { etag == nil }

    /// Adds an `If-None-Match` header if a validator is held.
    public func apply(to request: inout URLRequest) {
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
    }

    /// Reads a new validator from a response.
    ///
    /// A `304` keeps the current validator, since the data it describes is unchanged.
    public mutating func update(from response: HTTPURLResponse) {
        guard response.statusCode != 304 else { return }
        etag = response.value(forHTTPHeaderField: "ETag")
    }
}
