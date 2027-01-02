import Foundation
import GitLabKit
import os

/// Adapts GitLabKit's to-do list to ``ForgeAdapter`` for one GitLab.com or self-managed account.
///
/// GitLab has no notifications API like GitHub's. To-dos are the closest thing: they cover
/// items aimed at the user (mentions, assignments, review requests), not all activity.
/// Marking an item read marks its to-do done, so opening an item leaves it in the inbox.
actor GitLabAdapter: ForgeAdapter {
    let account: Account

    nonisolated var capabilities: AdapterCapabilities { account.kind.capabilities }

    private let client: GitLabClient
    private let token: @Sendable () async throws -> AccessToken

    /// The last to-dos fetched and the validator that describes them.
    ///
    /// Kept as one value so they're always replaced or dropped together.
    private var snapshot: Snapshot?

    /// Closed issues' details, keyed by issue rather than to-do since several to-dos can share
    /// one. See ``CachedDetails``.
    private var detailsCache: [IssueKey: CachedDetails] = [:]

    /// Whether projects are public, by project ID. See ``refreshVisibility(token:)``.
    private var visibilityCache: [Int: CachedVisibility] = [:]

    /// Whether anything uses ``InboxItem/isPrivate`` now, so projects are only looked up then.
    private let needsVisibility: @Sendable () -> Bool

    /// Creates an adapter.
    ///
    /// - Parameters:
    ///   - account: A GitLab account whose base URL is the API root, such as `https://gitlab.com/api/v4`.
    ///   - session: A session with its URL cache disabled.
    ///   - needsVisibility: Whether to look up which projects are public, one request each. To-dos
    ///     don't say, so without it every item counts as private.
    ///   - token: Returns the account's token, for example from the Keychain.
    init(account: Account, session: URLSession, needsVisibility: @escaping @Sendable () -> Bool = { false },
         token: @escaping @Sendable () async throws -> AccessToken) {
        self.account = account
        self.client = GitLabClient(baseURL: account.baseURL, session: session)
        self.needsVisibility = needsVisibility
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
            // Lookups may have failed or been off when these to-dos were fetched.
            await refreshVisibility(token: token)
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

        await refreshDetails(for: todos, token: token)
        let webURL = client.webURL
        let items = todos.map { todo in
            Self.makeItem(from: todo, details: IssueKey(todo).flatMap { detailsCache[$0]?.details }, accountID: account.id, webURL: webURL)
        }
        let previous = snapshot?.items
        // Confidential issues stay private wherever they are, so leave out their projects.
        let projectIDs = todos.filter { $0.target?.isConfidential != true }
            .compactMap { todo in todo.project.map { (String(todo.id), $0.id) } }
        snapshot = Snapshot(items: items, projectIDs: Dictionary(projectIDs) { first, _ in first },
                            conditions: response.metadata.conditions)
        await refreshVisibility(token: token)
        let current = snapshot?.items ?? items
        return FetchResult(items: current, changed: current != previous, nextPollAfter: pollAfter)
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

    // MARK: - Details

    /// Fetches details for closed issues whose details are missing or stale.
    ///
    /// GitLab records no close reason, so this asks which merge requests close each issue.
    /// Failures are ignored: the issue just shows as closed.
    private func refreshDetails(for todos: [Todo], token: AccessToken) async {
        var stale: [IssueKey: Date] = [:]
        for todo in todos where todo.target?.state == .closed {
            guard let key = IssueKey(todo) else { continue }
            let updatedAt = todo.target?.updatedAt ?? todo.updatedAt ?? todo.createdAt
            if detailsCache[key]?.updatedAt != updatedAt {
                stale[key] = updatedAt
            }
        }

        if !stale.isEmpty {
            // Fetch concurrently. Child tasks can't touch actor state, so each returns its
            // result and the loop below (back on the actor) stores it.
            let client = client
            let signpost = OSSignposter.read.beginInterval("Fetch details", id: OSSignposter.read.makeSignpostID(),
                                                           "account: \(self.account.id, privacy: .public), \(stale.count) issues")
            var failures = 0
            await withTaskGroup(of: (IssueKey, Details?).self) { group in
                for key in stale.keys {
                    group.addTask {
                        let mergeRequests = try? await client.mergeRequestsClosingIssue(projectID: key.projectID, issueIID: key.iid, token: token)
                        return (key, mergeRequests.map { Details(closedByMergeRequest: $0.contains { $0.state == .merged }) })
                    }
                }
                for await (key, details) in group {
                    if let details, let updatedAt = stale[key] {
                        detailsCache[key] = CachedDetails(updatedAt: updatedAt, details: details)
                    } else {
                        failures += 1
                    }
                }
            }
            OSSignposter.read.endInterval("Fetch details", signpost, "Fetched \(stale.count - failures) of \(stale.count) details")
            if failures > 0 {
                Logger.Network.read.error("Couldn't fetch \(failures) of \(stale.count) issue details for account \(self.account.id, privacy: .public)")
            }
        }

        // Drop entries for issues that are gone or reopened so the cache doesn't grow forever.
        let keys = Set(todos.filter { $0.target?.state == .closed }.compactMap(IssueKey.init))
        detailsCache = detailsCache.filter { keys.contains($0.key) }
    }

    /// Looks up which of the held to-dos' projects are public and updates the items to match.
    ///
    /// Answers are kept for a day, since a project can be made private later. A project that
    /// can't be looked up counts as private until a later fetch succeeds.
    private func refreshVisibility(token: AccessToken) async {
        guard needsVisibility(), let projectIDs = snapshot?.projectIDs else { return }
        let ids = Set(projectIDs.values)
        visibilityCache = visibilityCache.filter { ids.contains($0.key) && $0.value.checkedAt.timeIntervalSinceNow > -86_400 }

        let missing = ids.subtracting(visibilityCache.keys)
        if !missing.isEmpty {
            let client = client
            await withTaskGroup(of: (Int, ProjectVisibility?).self) { group in
                for id in missing {
                    group.addTask { (id, try? await client.projectVisibility(projectID: id, token: token)) }
                }
                for await (id, visibility) in group {
                    guard let visibility else { continue }
                    visibilityCache[id] = CachedVisibility(isPublic: visibility == .public, checkedAt: .now)
                }
            }
            let failures = missing.subtracting(visibilityCache.keys).count
            if failures > 0 {
                Logger.Network.read.error("Couldn't check whether \(failures) of \(missing.count) projects are public for account \(self.account.id, privacy: .public)")
            }
        }

        // Read the snapshot again: items may have been marked done during the requests.
        guard var updated = snapshot else { return }
        for index in updated.items.indices {
            guard let projectID = updated.projectIDs[updated.items[index].serviceID] else { continue }
            updated.items[index].isPrivate = visibilityCache[projectID]?.isPublic != true
        }
        snapshot = updated
    }

    // MARK: - Mapping

    /// Maps a GitLab to-do to an inbox item.
    ///
    /// - Parameters:
    ///   - details: The issue's details, if it's a closed issue whose details were fetched.
    ///   - webURL: The instance's web root, used when the to-do has no URL of its own.
    static func makeItem(from todo: Todo, details: Details? = nil, accountID: UUID, webURL: URL) -> InboxItem {
        let itemURL = todo.targetURL ?? todo.target?.webURL ?? webURL
        return InboxItem(
            accountID: accountID,
            serviceID: String(todo.id),
            repositoryHost: itemURL.host() ?? webURL.host() ?? "gitlab.com",
            repositoryFullName: repositoryFullName(for: todo),
            number: number(for: todo),
            title: todo.target?.title ?? todo.body ?? todo.targetType.rawValue,
            kind: kind(for: todo.targetType),
            state: state(for: todo.target?.state, details: details),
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

    /// Maps a target's state, showing an issue closed by a merged merge request as completed.
    static func state(for state: TargetState?, details: Details? = nil) -> ItemState {
        switch state {
        case .opened?: .open
        case .merged?: .merged
        case .closed? where details?.closedByMergeRequest == true: .completed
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

extension GitLabAdapter {
    /// Identifies an issue by its project and number, since several to-dos can share one.
    struct IssueKey: Hashable, Sendable {
        let projectID: Int
        let iid: Int

        /// The to-do's issue, or `nil` for other targets or when GitLab left out the IDs.
        init?(_ todo: Todo) {
            guard todo.targetType == .issue, let projectID = todo.project?.id, let iid = todo.target?.iid else { return nil }
            self.projectID = projectID
            self.iid = iid
        }
    }

    /// What the adapter learned about a closed issue beyond its to-do.
    struct Details: Sendable {
        /// Whether a merged merge request closed the issue.
        let closedByMergeRequest: Bool
    }

    /// Details as of the issue's `updated_at`, so they're fetched again only when it changes.
    struct CachedDetails {
        let updatedAt: Date
        let details: Details
    }
}

private extension GitLabAdapter {
    struct CachedVisibility {
        let isPublic: Bool
        let checkedAt: Date
    }

    struct Snapshot {
        var items: [InboxItem]
        /// The project of each to-do whose privacy depends on it, by ``InboxItem/serviceID``.
        let projectIDs: [String: Int]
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
