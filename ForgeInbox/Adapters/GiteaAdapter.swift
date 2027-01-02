import Foundation
import GiteaKit
import os

/// Adapts GiteaKit's notifications API to ``ForgeAdapter`` for one Gitea, Forgejo or Codeberg
/// account. The three share one API.
///
/// Neither server documents conditional requests, so each poll starts with the cheap unread
/// count. When it matches the items in memory and nothing changed since the newest of them,
/// the items stand; otherwise the full list is fetched.
actor GiteaAdapter: ForgeAdapter {
    let account: Account

    nonisolated var capabilities: AdapterCapabilities { account.kind.capabilities }

    private let client: GiteaClient
    private let token: @Sendable () async throws -> AccessToken

    /// The last threads fetched and what's needed to check them cheaply.
    ///
    /// Kept as one value so they're always replaced or dropped together.
    private var snapshot: Snapshot?

    /// Threads per page; instances often cap this at 50.
    private static let pageSize = 50

    /// Creates an adapter.
    ///
    /// - Parameters:
    ///   - account: An account whose base URL is the API root, such as `https://codeberg.org/api/v1`.
    ///   - session: A session with its URL cache disabled.
    ///   - token: Returns the account's token, for example from the Keychain.
    init(account: Account, session: URLSession, token: @escaping @Sendable () async throws -> AccessToken) {
        self.account = account
        self.client = GiteaClient(baseURL: account.baseURL, session: session)
        self.token = token
    }

    func fetch() async throws -> FetchResult {
        let result = try await OSSignposter.read.withInterval("Fetch inbox", account: account.id,
                                                                    outcome: { $0.changed ? "Fetched inbox" : "Inbox unchanged" }) {
            try await fetchItems()
        }
        if result.changed {
            Logger.Network.read.notice("Fetched \(result.items.count) items for account \(self.account.id, privacy: .public)")
        } else {
            Logger.Network.read.info("Inbox unchanged for account \(self.account.id, privacy: .public)")
        }
        return result
    }

    private func fetchItems() async throws -> FetchResult {
        let token = try await token()

        if let snapshot, let confirmedAt = try await confirmUnchanged(snapshot, token: token) {
            self.snapshot?.fetchedAt = confirmedAt
            return FetchResult(items: snapshot.items, changed: false, nextPollAfter: nil)
        }

        let requestedAt = Date.now
        let response = try await client.notifications(
            token: token,
            options: NotificationListOptions(statusTypes: [.unread], limit: Self.pageSize),
            conditions: snapshot?.conditions ?? .init()
        )
        let pollAfter = response.metadata.retryAfter
        // The server's clock, so the mark-read cutoff doesn't depend on this Mac's.
        let fetchedAt = response.metadata.date ?? requestedAt

        guard case .modified(var threads) = response.content else {
            snapshot?.fetchedAt = fetchedAt
            return FetchResult(items: snapshot?.items ?? [], changed: false, nextPollAfter: pollAfter)
        }

        // Follow pagination. Only the first page's validators matter for the next poll.
        var next = response.metadata.nextPageURL
        while let url = next {
            let page = try await client.notifications(at: url, token: token)
            if case .modified(let more) = page.content {
                threads += more
            }
            next = page.metadata.nextPageURL
        }

        let items = threads.map { Self.makeItem(from: $0, accountID: account.id, webURL: client.webURL) }
        let changed = items != snapshot?.items
        snapshot = Snapshot(threads: threads, items: items, conditions: response.metadata.conditions, fetchedAt: fetchedAt)
        return FetchResult(items: items, changed: changed, nextPollAfter: pollAfter)
    }

    /// Checks with at most two small requests whether the threads in memory are still current.
    ///
    /// - Returns: When the server confirmed it, or `nil` if the full list is needed.
    private func confirmUnchanged(_ snapshot: Snapshot, token: AccessToken) async throws -> Date? {
        let requestedAt = Date.now
        let count = try await client.unreadCount(token: token)
        guard count == snapshot.threads.count else { return nil }
        guard let newest = snapshot.threads.map(\.updatedAt).max() else {
            // No unread threads then or now.
            return requestedAt
        }

        // Same count, so nothing changed unless a thread was read while another arrived or
        // updated; that one would be newer than the newest held. `since` may include the
        // newest itself, so threads held unchanged don't count.
        let response = try await client.notifications(
            token: token,
            options: NotificationListOptions(statusTypes: [.unread], since: newest, limit: Self.pageSize)
        )
        guard case .modified(let recent) = response.content, response.metadata.nextPageURL == nil else { return nil }
        let held = Dictionary(snapshot.threads.map { ($0.id, $0.updatedAt) }) { a, _ in a }
        guard recent.allSatisfy({ held[$0.id] == $0.updatedAt }) else { return nil }
        return response.metadata.date ?? requestedAt
    }

    func markRead(_ item: InboxItem) async throws {
        guard let id = Int(item.serviceID) else { return }
        try await OSSignposter.read.withInterval("Mark read", account: account.id, outcome: { "Marked read" }) {
            try await client.markThreadRead(id: id, token: token())
        }
        snapshot?.remove { String($0.id) == item.serviceID }
        Logger.Network.read.notice("Marked thread \(item.serviceID, privacy: .private(mask: .hash)) read for account \(self.account.id, privacy: .public)")
    }

    // The bulk calls take last_read_at: the server leaves anything updated after it unread, so
    // threads that arrived after the last fetch, which the user hasn't seen, stay unread.

    func markAllRead() async throws {
        guard let cutoff = snapshot?.fetchedAt else { return }
        try await OSSignposter.read.withInterval("Mark all read", account: account.id, outcome: { "Marked all read" }) {
            try await client.markAllRead(lastReadAt: cutoff, token: token())
        }
        snapshot?.remove { _ in true }
        Logger.Network.read.notice("Marked all read for account \(self.account.id, privacy: .public)")
    }

    func markRepositoryRead(fullName: String) async throws {
        guard let cutoff = snapshot?.fetchedAt else { return }
        let parts = fullName.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        try await OSSignposter.read.withInterval("Mark repository read", account: account.id, outcome: { "Marked repository read" }) {
            try await client.markRepositoryRead(owner: parts[0], repo: parts[1], lastReadAt: cutoff, token: token())
        }
        snapshot?.remove { $0.repository.fullName == fullName }
        Logger.Network.read.notice("Marked repository \(fullName, privacy: .private(mask: .hash)) read for account \(self.account.id, privacy: .public)")
    }

    // MARK: - Mapping

    /// Maps a notification thread to an inbox item.
    ///
    /// - Parameter webURL: The instance's web root, used when the thread has no URL of its own.
    static func makeItem(from thread: NotificationThread, accountID: UUID, webURL: URL) -> InboxItem {
        let repositoryURL = thread.repository.htmlURL
        let itemURL = thread.subject.htmlURL ?? thread.subject.latestCommentHTMLURL ?? repositoryURL ?? webURL
        return InboxItem(
            accountID: accountID,
            serviceID: String(thread.id),
            repositoryHost: repositoryURL?.host() ?? webURL.host() ?? "",
            repositoryFullName: thread.repository.fullName,
            number: thread.subject.number,
            title: thread.subject.title,
            kind: kind(for: thread.subject.type),
            state: state(for: thread.subject.state),
            // Gitea and Forgejo don't say why a notification was sent.
            reason: nil,
            avatarURLs: [thread.repository.owner.avatarURL].compactMap { $0 }.map(sizedAvatarURL),
            updatedAt: thread.updatedAt,
            createdAt: nil,
            webURL: itemURL,
            unread: thread.unread,
            isPrivate: thread.repository.isPrivate,
        )
    }

    static func kind(for type: SubjectType) -> ItemKind {
        switch type {
        case .issue: .issue
        case .pull: .pullRequest
        case .commit: .commit
        case SubjectType(rawValue: "Release"): .release
        default: .other
        }
    }

    static func state(for state: SubjectState?) -> ItemState {
        switch state {
        case .open?: .open
        case .merged?: .merged
        // No close reason is given, so closed issues aren't shown as completed.
        case .closed?: .closed
        default: .unknown
        }
    }

    /// Asks for an avatar at ``AvatarSize/pixels`` instead of full size.
    ///
    /// Gravatar takes the size as `s`; the servers' own avatar links take `size`.
    static func sizedAvatarURL(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let name = components.host?.contains("gravatar") == true ? "s" : "size"
        var query = (components.queryItems ?? []).filter { $0.name != name }
        query.append(URLQueryItem(name: name, value: String(AvatarSize.pixels)))
        components.queryItems = query
        return components.url ?? url
    }
}

// MARK: - Supporting types

private extension GiteaAdapter {
    struct Snapshot {
        var threads: [NotificationThread]
        var items: [InboxItem]
        let conditions: ConditionalRequestState
        /// When the server last confirmed these threads were current; the cutoff for bulk mark-read.
        var fetchedAt: Date

        /// Removes matching threads and their items after marking them read.
        mutating func remove(where shouldRemove: (NotificationThread) -> Bool) {
            let removed = Set(threads.filter(shouldRemove).map { String($0.id) })
            threads.removeAll { removed.contains(String($0.id)) }
            items.removeAll { removed.contains($0.serviceID) }
        }
    }
}

extension GiteaError: RetryAfterProviding {
    public var retryAfter: Duration? {
        switch self {
        case .unauthorized(let metadata), .forbidden(let metadata, _), .rateLimited(let metadata), .unexpectedStatus(let metadata, _):
            metadata.retryAfter
        case .invalidResponse, .oauth:
            nil
        }
    }
}

extension GiteaError: SignInRequiring {
    public var requiresSignIn: Bool {
        switch self {
        case .unauthorized, .oauth(.invalidGrant, _): true
        default: false
        }
    }
}
