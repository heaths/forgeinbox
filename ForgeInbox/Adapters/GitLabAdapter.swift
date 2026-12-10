import Foundation
import GitLabKit
import os

/// Adapts GitLabKit's to-do list to ``ForgeAdapter`` for one GitLab.com or self-managed account.
///
/// GitLab has no notifications API like GitHub's. To-dos are the closest thing: they cover
/// items aimed at the user (mentions, assignments, review requests), not all activity.
/// Marking an item read marks its to-do done.
actor GitLabAdapter: ForgeAdapter {
    let account: Account

    // Repository-wide mark read falls back to one item at a time, which keeps newer to-dos.
    nonisolated var capabilities: AdapterCapabilities { [.markRead, .markAllRead] }

    private let client: GitLabClient
    private let token: @Sendable () async throws -> AccessToken

    /// The last to-dos fetched and the validator that describes them.
    ///
    /// Kept as one value so they're always replaced or dropped together.
    private var snapshot: Snapshot?

    /// Creates an adapter.
    ///
    /// - Parameters:
    ///   - account: A GitLab account whose base URL is the API root, such as `https://gitlab.com/api/v4`.
    ///   - session: A session with its URL cache disabled.
    ///   - token: Returns the account's token, for example from the Keychain.
    init(account: Account, session: URLSession, token: @escaping @Sendable () async throws -> AccessToken) {
        self.account = account
        self.client = GitLabClient(baseURL: account.baseURL, session: session)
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

        // GitLab answers 304 to a matching ETag, though it doesn't document it. Send the
        // validator only while we still hold the to-dos it describes.
        let response = try await client.todos(
            token: token,
            options: TodoListOptions(perPage: 100),
            conditions: snapshot?.conditions ?? .init()
        )
        let pollAfter = response.metadata.serverRequestedWait

        guard case .modified(var todos) = response.content else {
            return FetchResult(items: snapshot?.items ?? [], changed: false, nextPollAfter: pollAfter)
        }

        // Follow pagination. Only the first page's validator matters for the next poll.
        var next = response.metadata.nextPageURL
        while let url = next {
            let page = try await client.todos(at: url, token: token)
            if case .modified(let more) = page.content {
                todos += more
            }
            next = page.metadata.nextPageURL
        }

        let webURL = client.webURL
        let items = todos.map { Self.makeItem(from: $0, accountID: account.id, webURL: webURL) }
        let changed = items != snapshot?.items
        snapshot = Snapshot(items: items, conditions: response.metadata.conditions)
        return FetchResult(items: items, changed: changed, nextPollAfter: pollAfter)
    }

    func markRead(_ item: InboxItem) async throws {
        guard let id = Int(item.serviceID) else { return }
        try await OSSignposter.read.withInterval("Mark read", account: account.id, outcome: { "Marked read" }) {
            try await client.markTodoDone(id: id, token: token())
        }
        snapshot?.remove([item.serviceID])
        Logger.Network.read.notice("Marked to-do \(item.serviceID, privacy: .private(mask: .hash)) done for account \(self.account.id, privacy: .public)")
    }

    /// Marks each to-do from the last fetch done.
    ///
    /// GitLab's bulk endpoint would also mark to-dos created since the fetch, which the user
    /// hasn't seen, so this marks the fetched ones individually.
    func markAllRead() async throws {
        guard let items = snapshot?.items, !items.isEmpty else { return }
        let token = try await token()
        let client = client

        // Child tasks can't touch actor state, so each returns its ID (or error) and the loop
        // below, back on the actor, records it.
        var done: Set<String> = []
        var firstError: (any Error)?
        let signpost = OSSignposter.read.beginInterval("Mark all read", id: OSSignposter.read.makeSignpostID(),
                                                       "account: \(self.account.id, privacy: .public), \(items.count) to-dos")
        await withTaskGroup(of: (String, (any Error)?).self) { group in
            for item in items {
                guard let id = Int(item.serviceID) else { continue }
                group.addTask {
                    do {
                        try await client.markTodoDone(id: id, token: token)
                        return (item.serviceID, nil)
                    } catch {
                        return (item.serviceID, error)
                    }
                }
            }
            for await (serviceID, error) in group {
                if let error {
                    firstError = firstError ?? error
                } else {
                    done.insert(serviceID)
                }
            }
        }

        snapshot?.remove(done)
        if let firstError {
            OSSignposter.read.endInterval("Mark all read", signpost, "failed: \(firstError.logDescription, privacy: .public)")
            Logger.Network.read.error("Marked \(done.count) of \(items.count) to-dos done for account \(self.account.id, privacy: .public)")
            throw firstError
        }
        OSSignposter.read.endInterval("Mark all read", signpost, "Marked all read")
        Logger.Network.read.notice("Marked all \(done.count) to-dos done for account \(self.account.id, privacy: .public)")
    }

    func markRepositoryRead(fullName: String) async throws {
        // Not advertised in capabilities; InboxStore marks the items one at a time instead.
    }

    // MARK: - Mapping

    /// Maps a GitLab to-do to an inbox item.
    ///
    /// - Parameter webURL: The instance's web root, used when the to-do has no URL of its own.
    static func makeItem(from todo: Todo, accountID: UUID, webURL: URL) -> InboxItem {
        let itemURL = todo.targetURL ?? todo.target?.webURL ?? webURL
        return InboxItem(
            accountID: accountID,
            serviceID: String(todo.id),
            repositoryHost: itemURL.host() ?? webURL.host() ?? "gitlab.com",
            repositoryFullName: repositoryFullName(for: todo),
            number: number(for: todo),
            title: todo.target?.title ?? todo.body ?? todo.targetType.rawValue,
            kind: kind(for: todo.targetType),
            state: state(for: todo.target?.state),
            reason: reason(for: todo.actionName),
            avatarURLs: [todo.author?.avatarURL].compactMap { $0 }.map(sizedAvatarURL),
            updatedAt: todo.updatedAt ?? todo.createdAt,
            createdAt: todo.target?.createdAt ?? todo.createdAt,
            webURL: itemURL,
            unread: todo.state == .pending
        )
    }

    /// The project's `namespace/name`, the group's path for group-level to-dos such as epics,
    /// or else the path in the target URL before GitLab's `/-/` separator.
    static func repositoryFullName(for todo: Todo) -> String {
        if let path = todo.project?.pathWithNamespace { return path }
        if let path = todo.group?.fullPath { return path }
        guard let path = todo.targetURL?.path(), let range = path.range(of: "/-/") else { return "" }
        var prefix = String(path[..<range.lowerBound])
        if prefix.hasPrefix("/") { prefix.removeFirst() }
        if prefix.hasPrefix("groups/") { prefix.removeFirst("groups/".count) }
        return prefix
    }

    /// The issue, merge request or epic number (`iid`). Other targets have none.
    static func number(for todo: Todo) -> Int? {
        let numbered: Set<TargetType> = [.issue, .mergeRequest, .epic, .workItem]
        return numbered.contains(todo.targetType) ? todo.target?.iid : nil
    }

    static func kind(for type: TargetType) -> ItemKind {
        switch type {
        case .issue, .workItem: .issue
        case .mergeRequest: .pullRequest
        case .commit: .commit
        default: .other
        }
    }

    static func state(for state: TargetState?) -> ItemState {
        switch state {
        case .opened?: .open
        case .merged?: .merged
        // GitLab records no close reason, so closed issues aren't shown as completed.
        case .closed?, .locked?: .closed
        default: .unknown
        }
    }

    /// Maps GitLab actions to the shared labels in the plan's UI section.
    static func reason(for action: TodoAction) -> ItemReason {
        let label = switch action {
        case .mentioned, .directlyAddressed: String(localized: "mentioned", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .reviewRequested: String(localized: "review requested", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .reviewSubmitted: String(localized: "review submitted", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .assigned: String(localized: "assigned", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .buildFailed: String(localized: "build failed", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .approvalRequired: String(localized: "approval required", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        default: action.rawValue.replacingOccurrences(of: "_", with: " ")
        }
        return ItemReason(label: label, rawValue: action.rawValue)
    }

    /// Asks for an avatar at ``AvatarSize/pixels`` instead of full size.
    ///
    /// Gravatar takes the size as `s`; GitLab's own uploaded avatars take `width`.
    static func sizedAvatarURL(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let name = if components.host?.contains("gravatar") == true {
            "s"
        } else if components.path.contains("/uploads/") {
            "width"
        } else {
            nil as String?
        }
        guard let name else { return url }
        var query = (components.queryItems ?? []).filter { $0.name != name }
        query.append(URLQueryItem(name: name, value: String(AvatarSize.pixels)))
        components.queryItems = query
        return components.url ?? url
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

private extension GitLabAdapter {
    struct Snapshot {
        var items: [InboxItem]
        let conditions: ConditionalRequestState

        /// Removes items after their to-dos were marked done.
        mutating func remove(_ serviceIDs: Set<String>) {
            items.removeAll { serviceIDs.contains($0.serviceID) }
        }
    }
}

extension GitLabError: RetryAfterProviding {
    public var retryAfter: Duration? {
        switch self {
        case .unauthorized(let metadata), .insufficientScope(let metadata, _), .rateLimited(let metadata), .unexpectedStatus(let metadata, _):
            metadata.serverRequestedWait
        case .invalidResponse, .oauth:
            nil
        }
    }
}

extension GitLabError: SignInRequiring {
    public var requiresSignIn: Bool {
        switch self {
        case .unauthorized, .oauth(.invalidGrant): true
        default: false
        }
    }
}
