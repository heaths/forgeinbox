import Foundation
import os
import TangledKit

/// Adapts Tangled's notifications to ``ForgeAdapter`` for one ATProto account.
///
/// Tangled sends a notification per event. This shows one item per issue or pull request, dated
/// by its newest unread notification, like the other forges. Stars and follows are left out.
actor TangledAdapter: ForgeAdapter {
    let account: Account

    nonisolated var capabilities: AdapterCapabilities { account.kind.capabilities }

    private let client: TangledClient
    private let tokens: any ServiceTokenProviding

    /// The last notifications fetched and the items made from them, replaced together.
    private var snapshot: Snapshot?

    /// What the notifications are about, kept for when a later request for it fails.
    private var details = Details()

    /// Creates an adapter.
    ///
    /// - Parameters:
    ///   - account: An account whose user ID is its DID.
    ///   - session: A session with its URL cache disabled.
    ///   - tokens: Gets tokens for the notification service.
    init(account: Account, session: URLSession, tokens: any ServiceTokenProviding) {
        self.account = account
        client = TangledClient(session: session)
        self.tokens = tokens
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
        let client = client
        // The service returns at most 100 and has no further pages.
        let response = try await withToken(for: .listNotifications) { token in
            try await client.notifications(token: token, options: .init(unreadOnly: true, category: .work))
        }
        let entries = response.value.filter { !$0.read && $0.category != .social }

        await refreshDetails(for: entries)
        let items = Dictionary(grouping: entries, by: Self.serviceID)
            .compactMap { Self.makeItem(from: $1, details: details, accountID: account.id) }
            .sorted { ($0.updatedAt, $0.serviceID) > ($1.updatedAt, $1.serviceID) }

        // The service has no validators, so compare with the last fetch.
        let changed = items != snapshot?.items
        snapshot = Snapshot(entries: entries, items: items)
        return FetchResult(items: items, changed: changed, nextPollAfter: response.metadata.retryAfter)
    }

    // MARK: - Mark read

    func markRead(_ item: InboxItem) async throws {
        // A new adapter, such as after a new app password, hasn't fetched the notifications yet.
        if snapshot == nil { _ = try await fetchItems() }
        try await OSSignposter.read.withInterval("Mark read", account: account.id, outcome: { "Marked read" }) {
            try await markSeen([item])
        }
        Logger.Network.read.notice("Marked item \(item.serviceID, privacy: .private(mask: .hash)) read for account \(self.account.id, privacy: .public)")
    }

    func markAllRead() async throws {
        guard let items = snapshot?.items, !items.isEmpty else { return }
        try await OSSignposter.read.withInterval("Mark all read", account: account.id, outcome: { "Marked all read" }) {
            try await markSeen(items)
        }
        Logger.Network.read.notice("Marked all \(items.count) items read for account \(self.account.id, privacy: .public)")
    }

    func markRepositoryRead(fullName: String) async throws {
        // Not advertised in capabilities; InboxStore marks the items one at a time instead.
    }

    /// Marks each notification behind `items` read, one request each.
    ///
    /// Tangled's bulk methods would also mark notifications that arrived since the last fetch,
    /// which the user hasn't seen. For the same reason this skips any newer than its item.
    private func markSeen(_ items: [InboxItem]) async throws {
        let cutoffs = Dictionary(items.map { ($0.serviceID, $0.updatedAt) }) { max($0, $1) }
        let uris = (snapshot?.entries ?? []).filter { entry in
            cutoffs[Self.serviceID(for: entry)].map { entry.createdAt <= $0 } ?? false
        }.map(\.uri)

        // Child tasks return the outcome, and the loop below, back on the actor, records it.
        var seen: Set<String> = []
        var firstError: (any Error)?
        await withTaskGroup(of: (String, (any Error)?).self) { group in
            for uri in uris {
                group.addTask {
                    do {
                        try await self.updateSeen(uri: uri)
                        return (uri, nil)
                    } catch {
                        return (uri, error)
                    }
                }
            }
            for await (uri, error) in group {
                if let error {
                    firstError = firstError ?? error
                } else {
                    seen.insert(uri)
                }
            }
        }

        snapshot?.remove(seen)
        if let firstError {
            Logger.Network.read.error("Marked \(seen.count) of \(uris.count) notifications read for account \(self.account.id, privacy: .public)")
            throw firstError
        }
    }

    private func updateSeen(uri: String) async throws {
        let client = client
        try await withToken(for: .updateSeen) { try await client.updateSeen(uri: uri, token: $0) }
    }

    /// Runs `operation` with a service token, once more with a new one if the service rejects it.
    private func withToken<Value: Sendable>(for method: NotificationMethod, _ operation: @Sendable (ServiceToken) async throws -> Value) async throws -> Value {
        let token = try await tokens.token(for: method)
        do {
            return try await operation(token)
        } catch TangledError.forbidden {
            await tokens.discard(token, for: method)
            return try await operation(tokens.token(for: method))
        }
    }

    // MARK: - Details

    /// Fetches what the notifications are about, keeping what's known if a request fails.
    private func refreshDetails(for entries: [NotificationEntry]) async {
        guard !entries.isEmpty else {
            details = Details()
            return
        }
        let subjects = Set(entries.compactMap(\.subject))
        let repositories = Set(entries.compactMap(\.repoDid))

        // Fetched on every poll, since a ticket can change state without a notification.
        async let ticketsRequest = client.tickets(at: subjects)
        async let repositoriesRequest = client.repositories(dids: repositories)
        do {
            details.tickets = try await ticketsRequest
        } catch {
            details.tickets = details.tickets.filter { subjects.contains($0.key) }
            logDetailsFailure("tickets", error)
        }
        do {
            details.repositories = try await repositoriesRequest
        } catch {
            details.repositories = details.repositories.filter { repositories.contains($0.key) }
            logDetailsFailure("repositories", error)
        }

        // Handles rarely change, so each is looked up once.
        let people = Set(details.repositories.values.map(\.declaration.owner))
            .union(entries.filter { $0.repoDid == nil }.map(\.actorDid))
        details.handles = details.handles.filter { people.contains($0.key) }
        let client = client
        await withTaskGroup(of: (String, String?).self) { group in
            for did in people where details.handles[did] == nil {
                group.addTask { (did, try? await client.handle(did: did)) }
            }
            for await (did, handle) in group {
                details.handles[did] = handle
            }
        }
    }

    private func logDetailsFailure(_ kind: String, _ error: any Error) {
        Logger.Network.read.error("Couldn't fetch \(kind, privacy: .public) for account \(self.account.id, privacy: .public): \(error.logDescription, privacy: .public)")
    }

    // MARK: - Mapping

    /// The issue or pull request's address, which its notifications share, or else the
    /// notification's own key.
    static func serviceID(for entry: NotificationEntry) -> String {
        entry.subject ?? entry.uri
    }

    /// Makes one item from the unread notifications about one subject, or `nil` if there are none.
    static func makeItem(from entries: [NotificationEntry], details: Details = Details(), accountID: UUID) -> InboxItem? {
        let entries = entries.sorted { $0.createdAt > $1.createdAt }
        guard let newest = entries.first else { return nil }
        let ticket = newest.subject.flatMap { details.tickets[$0] }
        let kind = kind(for: newest, ticket: ticket)
        let place = place(for: newest, details: details)

        var actors: [String] = []
        for entry in entries where !actors.contains(entry.actorDid) { actors.append(entry.actorDid) }

        return InboxItem(
            accountID: accountID,
            serviceID: serviceID(for: newest),
            repositoryHost: TangledClient.webURL.host() ?? "tangled.org",
            repositoryFullName: place,
            // Older tickets have a timestamp-based key instead of a number.
            number: newest.subject.flatMap(RecordAddress.init).flatMap { Int($0.key) },
            // Private repositories and old-format tickets have no public details; say what it is.
            title: ticket?.title.text ?? (kind == .other ? place : ItemState.unknown.label(for: kind)),
            kind: kind,
            state: state(for: ticket),
            reason: reason(for: newest.type),
            avatarURLs: actors.prefix(2).map { TangledClient.avatarURL(did: $0, size: AvatarSize.pixels) },
            updatedAt: newest.createdAt,
            createdAt: ticket?.createdAt,
            webURL: webURL(for: newest, kind: kind, details: details),
            unread: true,
            // Only public repositories have details.
            isPrivate: newest.repoDid.flatMap { details.repositories[$0] } == nil,
        )
    }

    /// The repository's `owner/name`, or its DID when its details aren't public. Invitations
    /// without a repository show who sent them.
    private static func place(for entry: NotificationEntry, details: Details) -> String {
        guard let did = entry.repoDid else { return details.handles[entry.actorDid] ?? entry.actorDid }
        guard let declaration = details.repositories[did]?.declaration else { return did }
        return "\(details.handles[declaration.owner] ?? declaration.owner)/\(declaration.name)"
    }

    static func kind(for entry: NotificationEntry, ticket: Ticket?) -> ItemKind {
        if entry.pullAt != nil || ticket?.isPull == true { return .pullRequest }
        return entry.issueAt == nil ? .other : .issue
    }

    static func state(for ticket: Ticket?) -> ItemState {
        guard let ticket else { return .unknown }
        return switch ticket.state {
        case .open: .open
        case .completed: ticket.isPull ? .merged : .completed
        case .closed: .closed
        default: .unknown
        }
    }

    /// Maps Tangled's types to the shared labels in the plan's UI section.
    static func reason(for type: NotificationType) -> ItemReason {
        let label = switch type {
        case .userMentioned: String(localized: "mentioned", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .issueCommented, .pullCommented: String(localized: "commented", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .issueAssigned, .pullAssigned: String(localized: "assigned", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .issueCreated, .pullCreated: String(localized: "subscribed", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .issueClosed, .issueReopened, .issueUnassigned, .pullMerged, .pullClosed, .pullReopened, .pullUnassigned:
            String(localized: "state changed", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        case .knotInvited, .collaboratorInvited, .orgMemberInvited:
            String(localized: "invited", comment: "Why an item is in the inbox, shown lowercase after the account name.")
        default: type.rawValue.replacingOccurrences(of: "_", with: " ")
        }
        return ItemReason(label: label, rawValue: type.rawValue)
    }

    /// The page for a notification, following the links on Tangled's own notifications page.
    static func webURL(for entry: NotificationEntry, kind: ItemKind, details: Details) -> URL {
        let page = TangledClient.webURL.appending(path: place(for: entry, details: details))
        // Issues can't be addressed under a repository that's only known by its DID.
        guard let did = entry.repoDid, details.repositories[did] != nil,
              let subject = entry.subject.flatMap(RecordAddress.init)
        else { return page }

        let url = page.appending(path: kind == .pullRequest ? "pulls/\(subject.key)/latest" : "issues/\(subject.key)")
        guard let source = RecordAddress(entry.uri), source.collection == RecordAddress.commentCollection,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        components.fragment = "comment-\(source.key)"
        return components.url ?? url
    }
}

// MARK: - Supporting types

extension TangledAdapter {
    /// What the adapter learned from Tangled's public API about the current notifications.
    struct Details: Sendable {
        /// Issues and pull requests by address.
        var tickets: [String: Ticket] = [:]
        /// Repositories by DID.
        var repositories: [String: Repository] = [:]
        /// Users' handles by DID.
        var handles: [String: String] = [:]
    }
}

private extension TangledAdapter {
    struct Snapshot {
        var entries: [NotificationEntry]
        var items: [InboxItem]

        /// Removes notifications after marking them read, and items that have none left.
        mutating func remove(_ uris: Set<String>) {
            entries.removeAll { uris.contains($0.uri) }
            let remaining = Set(entries.map(TangledAdapter.serviceID))
            items.removeAll { !remaining.contains($0.serviceID) }
        }
    }
}

private extension NotificationEntry {
    /// The address of the issue or pull request it's about, if any.
    nonisolated var subject: String? { issueAt ?? pullAt }
}

extension TangledError: RetryAfterProviding {
    public var retryAfter: Duration? {
        switch self {
        case .unauthorized(let metadata), .forbidden(let metadata, _), .rateLimited(let metadata), .unexpectedStatus(let metadata, _):
            metadata.retryAfter
        case .invalidResponse, .accountNotFound, .mainPassword, .oauth:
            nil
        }
    }
}

extension TangledError: SignInRequiring {
    public var requiresSignIn: Bool {
        switch self {
        case .unauthorized, .mainPassword, .oauth(.invalidGrant): true
        default: false
        }
    }
}
