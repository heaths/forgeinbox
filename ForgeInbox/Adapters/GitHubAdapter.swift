import Foundation
import GitHubKit

/// Adapts GitHubKit's notifications API to ``ForgeAdapter`` for one github.com or GitHub
/// Enterprise Server account.
actor GitHubAdapter: ForgeAdapter {
    let account: Account

    nonisolated var capabilities: AdapterCapabilities { [.markRead, .markAllRead] }

    private let client: GitHubClient
    private let token: @Sendable () async throws -> AccessToken

    /// The last notifications fetched and the validators that describe them.
    ///
    /// Kept as one value so they're always replaced or dropped together.
    private var snapshot: Snapshot?

    /// Issue and pull request details, keyed by thread ID. See ``CachedDetails``.
    private var detailsCache: [String: CachedDetails] = [:]

    /// Creates an adapter.
    ///
    /// - Parameters:
    ///   - account: A GitHub account.
    ///   - session: A session with its URL cache disabled.
    ///   - token: Returns the account's token, for example from the Keychain.
    init(account: Account, session: URLSession, token: @escaping @Sendable () async throws -> AccessToken) {
        self.account = account
        self.client = GitHubClient(baseURL: account.baseURL, session: session)
        self.token = token
    }

    func fetch() async throws -> FetchResult {
        let token = try await token()

        // Send validators only while we still hold the threads they describe.
        let response = try await client.notifications(token: token, conditions: snapshot?.conditions ?? .init())
        let pollAfter = Self.longest(response.metadata.pollInterval, response.metadata.retryAfter)

        guard case .modified(var threads) = response.content else {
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

        await refreshDetails(for: threads, token: token)
        let items = threads.map { thread in
            Self.makeItem(from: thread, details: detailsCache[thread.id]?.details, accountID: account.id)
        }
        snapshot = Snapshot(threads: threads, items: items, conditions: response.metadata.conditions)
        return FetchResult(items: items, changed: true, nextPollAfter: pollAfter)
    }

    func markRead(_ item: InboxItem) async throws {
        try await client.markThreadRead(id: item.serviceID, token: token())
        snapshot?.remove { $0.id == item.serviceID }
    }

    func markAllRead(upTo date: Date) async throws {
        try await client.markAllRead(lastReadAt: date, token: token())
        snapshot?.remove { $0.updatedAt <= date }
    }

    // MARK: - Details

    /// Fetches state and author for issues and pull requests whose details are missing or stale.
    ///
    /// Failures are ignored: the item just shows an unknown state.
    private func refreshDetails(for threads: [NotificationThread], token: AccessToken) async {
        let stale = threads.filter { thread in
            guard thread.subject.type == .issue || thread.subject.type == .pullRequest,
                  thread.subject.url != nil
            else { return false }
            return detailsCache[thread.id]?.updatedAt != thread.updatedAt
        }

        // Fetch concurrently. Child tasks can't touch actor state, so each returns its
        // result and the loop below (back on the actor) stores it.
        let client = client
        await withTaskGroup(of: (NotificationThread, SubjectDetails?).self) { group in
            for thread in stale {
                group.addTask {
                    let details = try? await client.subjectDetails(at: thread.subject.url!, token: token)
                    return (thread, details)
                }
            }
            for await (thread, details) in group {
                if let details {
                    detailsCache[thread.id] = CachedDetails(updatedAt: thread.updatedAt, details: details)
                }
            }
        }

        // Drop entries for threads that are gone so the cache doesn't grow forever.
        let ids = Set(threads.map(\.id))
        detailsCache = detailsCache.filter { ids.contains($0.key) }
    }

    // MARK: - Mapping

    /// Maps a GitHub notification thread to an inbox item.
    static func makeItem(from thread: NotificationThread, details: SubjectDetails?, accountID: UUID) -> InboxItem {
        // Author first, then repository owner, without duplicates.
        var avatars: [URL] = []
        for url in [details?.user?.avatarURL, thread.repository.owner.avatarURL].compactMap({ $0 }) where !avatars.contains(url) {
            avatars.append(url)
        }

        return InboxItem(
            accountID: accountID,
            serviceID: thread.id,
            repositoryHost: thread.repository.htmlURL.host() ?? "github.com",
            repositoryFullName: thread.repository.fullName,
            number: details?.number ?? thread.subject.url.flatMap { Int($0.lastPathComponent) },
            title: thread.subject.title,
            kind: kind(for: thread.subject.type),
            state: state(for: thread.subject.type, details: details),
            reason: reason(for: thread.reason),
            avatarURLs: avatars,
            updatedAt: thread.updatedAt,
            createdAt: details?.createdAt,
            webURL: details?.htmlURL ?? thread.webURL,
            unread: thread.unread
        )
    }

    static func kind(for type: SubjectType) -> ItemKind {
        switch type {
        case .issue: .issue
        case .pullRequest: .pullRequest
        case .discussion: .discussion
        case .commit: .commit
        case .release: .release
        default: .other
        }
    }

    static func state(for type: SubjectType, details: SubjectDetails?) -> ItemState {
        guard let details else { return .unknown }
        if details.isOpen { return .open }
        if details.merged == true { return .merged }
        // "completed" is GitHub's default close reason; anything else (not_planned, duplicate) is gray.
        if type == .issue, details.stateReason == .completed { return .completed }
        return .closed
    }

    /// Maps GitHub reasons to the shared labels in the plan's UI section.
    static func reason(for reason: NotificationReason) -> ItemReason {
        let label = switch reason {
        case .comment: "commented"
        case .mention, .teamMention: "mentioned"
        case .reviewRequested: "review requested"
        case .assign: "assigned"
        case .author: "author"
        case .stateChange: "state changed"
        case .subscribed, .manual: "subscribed"
        case .ciActivity: "CI activity"
        default: reason.rawValue.replacingOccurrences(of: "_", with: " ")
        }
        return ItemReason(label: label, rawValue: reason.rawValue)
    }

    /// Returns the longer of two optional durations.
    private static func longest(_ a: Duration?, _ b: Duration?) -> Duration? {
        switch (a, b) {
        case let (a?, b?): max(a, b)
        default: a ?? b
        }
    }
}

// MARK: - Supporting types

private extension GitHubAdapter {
    struct Snapshot {
        var threads: [NotificationThread]
        var items: [InboxItem]
        let conditions: ConditionalRequestState

        /// Removes matching threads and their items after marking them read.
        ///
        /// The validators stay: GitHub's next answer either confirms nothing else changed
        /// (`304`, and these threads are already gone) or sends a fresh list.
        mutating func remove(where shouldRemove: (NotificationThread) -> Bool) {
            let removed = Set(threads.filter(shouldRemove).map(\.id))
            threads.removeAll { removed.contains($0.id) }
            items.removeAll { removed.contains($0.serviceID) }
        }
    }

    /// Details plus the thread update time they were fetched for, so a newer thread refetches.
    struct CachedDetails {
        let updatedAt: Date
        let details: SubjectDetails
    }
}
