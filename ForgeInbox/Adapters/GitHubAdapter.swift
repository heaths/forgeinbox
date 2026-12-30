import Foundation
import GitHubKit
import os

/// Adapts GitHubKit's notifications API to ``ForgeAdapter`` for one github.com or GitHub
/// Enterprise Server account.
actor GitHubAdapter: ForgeAdapter {
    let account: Account

    nonisolated var capabilities: AdapterCapabilities { account.kind.capabilities }

    private let client: GitHubClient
    private let token: @Sendable () async throws -> AccessToken

    /// The last notifications fetched and the validators that describe them.
    ///
    /// Kept as one value so they're always replaced or dropped together.
    private var snapshot: Snapshot?

    /// Issue, pull request and release details, keyed by thread ID. See ``CachedDetails``.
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
        let requestedAt = Date.now

        // Send validators only while we still hold the threads they describe.
        let response = try await client.notifications(token: token, conditions: snapshot?.conditions ?? .init())
        let pollAfter = Self.longest(response.metadata.pollInterval, response.metadata.serverRequestedWait)
        // GitHub's own clock, so the mark-read cutoff doesn't depend on this Mac's.
        let fetchedAt = response.metadata.date ?? requestedAt

        guard case .modified(var threads) = response.content else {
            // A 304 confirms the items are still current as of this response.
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

        await refreshDetails(for: threads, token: token)
        let items = threads.map { thread in
            Self.makeItem(from: thread, details: detailsCache[thread.id]?.details, accountID: account.id)
        }
        snapshot = Snapshot(threads: threads, items: items, conditions: response.metadata.conditions, fetchedAt: fetchedAt)
        return FetchResult(items: items, changed: true, nextPollAfter: pollAfter)
    }

    func markRead(_ item: InboxItem) async throws {
        try await OSSignposter.read.withInterval("Mark read", account: account.id, outcome: { "Marked read" }) {
            try await client.markThreadRead(id: item.serviceID, token: token())
        }
        snapshot?.remove { $0.id == item.serviceID }
        Logger.Network.read.notice("Marked thread \(item.serviceID, privacy: .private(mask: .hash)) read for account \(self.account.id, privacy: .public)")
    }

    // The bulk calls take last_read_at: GitHub leaves anything updated after it unread. Using
    // the time of the last fetch, not the newest item's update time, marks everything shown,
    // including threads the user marked unread (whose update time is older than that), while
    // anything that arrived after the fetch stays unread.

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
        // fullName is "owner/repo"; GitHubKit takes the two parts separately.
        let parts = fullName.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        try await OSSignposter.read.withInterval("Mark repository read", account: account.id, outcome: { "Marked repository read" }) {
            try await client.markRepositoryRead(owner: parts[0], repo: parts[1], lastReadAt: cutoff, token: token())
        }
        snapshot?.remove { $0.repository.fullName == fullName }
        Logger.Network.read.notice("Marked repository \(fullName, privacy: .private(mask: .hash)) read for account \(self.account.id, privacy: .public)")
    }

    // MARK: - Details

    /// Fetches details for issues, pull requests and releases whose details are missing or stale.
    ///
    /// Failures are ignored: the item just shows an unknown state.
    private func refreshDetails(for threads: [NotificationThread], token: AccessToken) async {
        let detailedTypes: Set<SubjectType> = [.issue, .pullRequest, .release]
        let stale = threads.filter { thread in
            guard detailedTypes.contains(thread.subject.type), thread.subject.url != nil else { return false }
            return detailsCache[thread.id]?.updatedAt != thread.updatedAt
        }

        // Fetch concurrently. Child tasks can't touch actor state, so each returns its
        // result and the loop below (back on the actor) stores it.
        let client = client
        let signpost = OSSignposter.read.beginInterval("Fetch details", id: OSSignposter.read.makeSignpostID(),
                                                       "account: \(self.account.id, privacy: .public), \(stale.count) subjects")
        var failures = 0
        await withTaskGroup(of: (NotificationThread, Details?).self) { group in
            for thread in stale {
                group.addTask {
                    let url = thread.subject.url!
                    // Release URLs end in a numeric ID the web doesn't serve; only the
                    // release itself knows its tag-based page.
                    let details: Details? = if thread.subject.type == .release {
                        try? await .release(client.release(at: url, token: token))
                    } else {
                        try? await .issueOrPullRequest(client.subjectDetails(at: url, token: token))
                    }
                    return (thread, details)
                }
            }
            for await (thread, details) in group {
                if let details {
                    detailsCache[thread.id] = CachedDetails(updatedAt: thread.updatedAt, details: details)
                } else {
                    failures += 1
                }
            }
        }
        OSSignposter.read.endInterval("Fetch details", signpost, "Fetched \(stale.count - failures) of \(stale.count) details")
        if failures > 0 {
            Logger.Network.read.error("Couldn't fetch \(failures) of \(stale.count) subject details for account \(self.account.id, privacy: .public)")
        }

        // Drop entries for threads that are gone so the cache doesn't grow forever.
        let ids = Set(threads.map(\.id))
        detailsCache = detailsCache.filter { ids.contains($0.key) }
    }

    // MARK: - Mapping

    /// Maps a GitHub notification thread to an inbox item.
    static func makeItem(from thread: NotificationThread, details: Details?, accountID: UUID) -> InboxItem {
        // Author first, then repository owner, without duplicates.
        var avatars: [URL] = []
        for url in [details?.author?.avatarURL, thread.repository.owner.avatarURL].compactMap({ $0 }).map(sizedAvatarURL) where !avatars.contains(url) {
            avatars.append(url)
        }

        return InboxItem(
            accountID: accountID,
            serviceID: thread.id,
            repositoryHost: thread.repository.htmlURL.host() ?? "github.com",
            repositoryFullName: thread.repository.fullName,
            number: number(for: thread, details: details),
            title: thread.subject.title,
            kind: kind(for: thread.subject.type),
            state: state(for: thread.subject.type, details: details?.issueOrPullRequest),
            reason: reason(for: thread.reason),
            avatarURLs: avatars,
            updatedAt: thread.updatedAt,
            createdAt: details?.createdAt,
            webURL: details?.htmlURL ?? thread.webURL,
            unread: thread.unread,
            isPrivate: thread.repository.isPrivate || !publicSubjects.contains(thread.subject.type),
        )
    }

    /// Subjects anyone can see in a public repository. Others, such as security alerts, may
    /// only be visible to its maintainers.
    private static let publicSubjects: Set<SubjectType> = [.issue, .pullRequest, .discussion, .commit, .release, .checkSuite]

    /// Asks for an avatar at ``AvatarSize/pixels`` instead of full size (often 460 pixels or more).
    ///
    /// GitHub and GitHub Enterprise Server avatar URLs take an `s` parameter with the size in pixels.
    static func sizedAvatarURL(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var query = (components.queryItems ?? []).filter { $0.name != "s" }
        query.append(URLQueryItem(name: "s", value: String(AvatarSize.pixels)))
        components.queryItems = query
        return components.url ?? url
    }

    /// The issue or pull request number. Other subjects' URLs end in IDs or SHAs, not numbers.
    static func number(for thread: NotificationThread, details: Details?) -> Int? {
        guard thread.subject.type == .issue || thread.subject.type == .pullRequest else { return nil }
        return details?.issueOrPullRequest?.number ?? thread.subject.url.flatMap { Int($0.lastPathComponent) }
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
        case .comment: String(localized: "commented", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .mention, .teamMention: String(localized: "mentioned", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .reviewRequested: String(localized: "review requested", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .assign: String(localized: "assigned", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .author: String(localized: "author", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .stateChange: String(localized: "state changed", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .subscribed, .manual: String(localized: "subscribed", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .ciActivity: String(localized: "CI activity", comment: "Why an item is in the inbox, shown lowercase after the account name.")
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

    // MARK: - Subject details

    /// What a subject's API URL returned, which depends on the subject type.
    enum Details: Sendable {
        case issueOrPullRequest(SubjectDetails)
        case release(Release)

        /// Issue or pull request state, or `nil` for a release.
        var issueOrPullRequest: SubjectDetails? {
            if case .issueOrPullRequest(let details) = self { details } else { nil }
        }

        var htmlURL: URL {
            switch self {
            case .issueOrPullRequest(let details): details.htmlURL
            case .release(let release): release.htmlURL
            }
        }

        var author: User? {
            switch self {
            case .issueOrPullRequest(let details): details.user
            case .release(let release): release.author
            }
        }

        var createdAt: Date? {
            switch self {
            case .issueOrPullRequest(let details): details.createdAt
            case .release(let release): release.publishedAt ?? release.createdAt
            }
        }
    }
}

// MARK: - Server waits

extension ResponseMetadata {
    /// `Retry-After`, or the time until the rate limit resets when no requests remain.
    nonisolated var serverRequestedWait: Duration? {
        if let retryAfter { return retryAfter }
        guard let rateLimit, rateLimit.remaining == 0 else { return nil }
        return .seconds(max(rateLimit.reset.timeIntervalSinceNow, 0))
    }
}

// MARK: - Supporting types

private extension GitHubAdapter {
    struct Snapshot {
        var threads: [NotificationThread]
        var items: [InboxItem]
        let conditions: ConditionalRequestState
        /// When GitHub last confirmed these threads were current; the cutoff for bulk mark-read.
        var fetchedAt: Date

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
        let details: Details
    }

}

extension GitHubError: RetryAfterProviding {
    public var retryAfter: Duration? {
        switch self {
        case .unauthorized(let metadata), .rateLimited(let metadata), .unexpectedStatus(let metadata, _):
            metadata.serverRequestedWait
        case .invalidResponse, .deviceFlow:
            nil
        }
    }
}

extension GitHubError: SignInRequiring {
    public var requiresSignIn: Bool {
        switch self {
        case .unauthorized, .deviceFlow(.badRefreshToken): true
        default: false
        }
    }
}
