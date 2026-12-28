import Foundation

// ┌──────────────────────────────────────────────────────────────────────────────────────────┐
// │ WARNING: TANGLED'S NOTIFICATION API IS UNDOCUMENTED AND MAY CHANGE WITHOUT NOTICE.       │
// │                                                                                          │
// │ Tangled's docs don't describe these methods, and the "temp" in their names               │
// │ (org.tangled.temp.notification.*) suggests they're not final. We assume that third-party │
// │ apps may use them: any ATProto account can authorize a call, and the service has no list │
// │ of allowed clients. Tangled hasn't confirmed that. If this stops working, compare        │
// │ lexicons/temp/notification and deliberi/xrpc in https://tangled.org/tangled.org/core.    │
// └──────────────────────────────────────────────────────────────────────────────────────────┘

/// The notification methods this Kit calls. A service token works for one method only.
public enum NotificationMethod: String, Sendable, Hashable, CaseIterable {
    case listNotifications = "org.tangled.temp.notification.listNotifications"
    case updateSeen = "org.tangled.temp.notification.updateSeen"

    /// The OAuth scope that allows getting a service token for this method and nothing else.
    public var scope: String {
        // "#" is reserved in scopes, so it's percent-encoded.
        "rpc:\(rawValue)?aud=\(TangledClient.notificationsAudience.replacingOccurrences(of: "#", with: "%23"))"
    }
}

/// A client for Tangled's notifications and the public API that describes what they're about.
///
/// It holds no tokens, timers or caches. Get a ``ServiceToken`` from ``PDSClient`` for the
/// notification methods; the others need no sign-in.
public struct TangledClient: Sendable {
    /// Tangled's website.
    public static let webURL = URL(string: "https://tangled.org")!

    /// Tangled's public read API, called Bobbin.
    static let apiURL = URL(string: "https://api.tangled.org")!

    /// Tangled's notification service, called deliberi.
    static let notificationsURL = URL(string: "https://notifs.tangled.network")!

    /// Who service tokens for ``notificationsURL`` are meant for.
    static let notificationsAudience = "did:web:notifs.tangled.network#tangled_deliberi"

    /// The most records the public API returns per request.
    static let batchSize = 50

    private let xrpc: XRPC

    /// Creates a client.
    ///
    /// - Parameter session: The session to send requests with.
    public init(session: URLSession) {
        xrpc = XRPC(session: session, usesServiceTokens: true)
    }

    // MARK: - Notifications

    /// Lists the user's newest notifications, newest first.
    ///
    /// - Parameter token: A token for ``NotificationMethod/listNotifications``.
    public func notifications(token: ServiceToken, options: NotificationListOptions = .init()) async throws -> Response<[NotificationEntry]> {
        struct Body: Decodable, Sendable { let notifications: [NotificationEntry] }
        var query = [URLQueryItem(name: "limit", value: String(options.limit))]
        if options.unreadOnly { query.append(URLQueryItem(name: "read", value: "unread")) }
        if let category = options.category { query.append(URLQueryItem(name: "category", value: category.rawValue)) }

        var request = XRPC.request(NotificationMethod.listNotifications.rawValue, at: Self.notificationsURL, query: query)
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        let response = try await xrpc.send(request, as: Body.self)
        return Response(value: response.value.notifications, metadata: response.metadata)
    }

    /// Marks one notification read or unread.
    ///
    /// - Parameters:
    ///   - uri: The notification's ``NotificationEntry/uri``.
    ///   - token: A token for ``NotificationMethod/updateSeen``.
    public func updateSeen(uri: String, read: Bool = true, token: ServiceToken) async throws {
        struct Body: Encodable { let uri: String; let read: Bool }
        var request = try XRPC.post(NotificationMethod.updateSeen.rawValue, at: Self.notificationsURL, body: Body(uri: uri, read: read))
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        try await xrpc.perform(request)
    }

    // MARK: - Details

    /// Fetches issues and pull requests by address.
    ///
    /// Addresses of other records are skipped, since one of them, such as an old-format issue,
    /// would fail the whole request.
    /// - Returns: The tickets found, by address. Private and deleted ones are missing.
    public func tickets(at uris: some Sequence<String>) async throws -> [String: Ticket] {
        let tickets = Set(uris).filter { RecordAddress($0)?.collection == RecordAddress.ticketCollection }
        return try await records("org.tangled.track.getTickets", parameter: "uris", values: tickets)
    }

    /// Fetches repositories by DID.
    ///
    /// - Returns: The repositories found, by DID. Private and deleted ones are missing.
    public func repositories(dids: some Sequence<String>) async throws -> [String: Repository] {
        let records: [String: Repository] = try await records("org.tangled.repo.getReposByRepoDids", parameter: "dids", values: Set(dids))
        return Dictionary(records.compactMap { uri, repository in RecordAddress(uri).map { ($0.did, repository) } }) { first, _ in first }
    }

    /// Looks up a user's current handle for display, or `nil` if they have no valid one.
    public func handle(did: String) async throws -> String? {
        let request = XRPC.request("blue.microcosm.identity.resolveMiniDoc", at: Self.apiURL, query: [URLQueryItem(name: "identifier", value: did)])
        let handle = try await xrpc.send(request, as: MiniDoc.self).value.handle
        return handle == "handle.invalid" ? nil : handle
    }

    /// Where Tangled's website serves a user's avatar. Redirects to the image.
    public static func avatarURL(did: String, size: Int) -> URL {
        webURL.appending(path: "avatar/\(did)").appending(queryItems: [URLQueryItem(name: "size", value: String(size))])
    }

    /// Fetches records by address in batches, skipping any this version can't read.
    private func records<Value: Decodable & Sendable>(_ method: String, parameter: String, values: Set<String>) async throws -> [String: Value] {
        let sorted = values.sorted()
        var found: [String: Value] = [:]
        for start in stride(from: 0, to: sorted.count, by: Self.batchSize) {
            let batch = sorted[start..<min(start + Self.batchSize, sorted.count)]
            let request = XRPC.request(method, at: Self.apiURL, query: batch.map { URLQueryItem(name: parameter, value: $0) })
            for record in try await xrpc.send(request, as: RecordList<Value>.self).value.items {
                if let uri = record.uri, let value = record.value { found[uri] = value }
            }
        }
        return found
    }
}

/// Records from the public API. One this version can't read decodes with a `nil` value instead of
/// failing the rest.
private struct RecordList<Value: Decodable & Sendable>: Decodable, Sendable {
    struct Record: Decodable, Sendable {
        let uri: String?
        let value: Value?

        private enum CodingKeys: CodingKey { case uri, value }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            uri = try? container.decode(String.self, forKey: .uri)
            value = try? container.decode(Value.self, forKey: .value)
        }
    }

    let items: [Record]
}
