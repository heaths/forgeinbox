import Foundation
import GitHubKit
import GitLabKit
import GiteaKit
import Observation
import TangledKit
import os

/// Every account's current items, plus refresh and mark-read actions for the UI.
///
/// ``PollEngine`` decides when each account refreshes; the store only fetches and holds items.
@Observable
final class InboxStore {
    /// All accounts' items, unsorted. Use ``sections(for:accounts:grouping:sort:filter:)`` to display them.
    ///
    /// Stored rather than computed, so reading it doesn't build a new array each time, and an
    /// unchanged list compares equal at once (arrays sharing storage skip comparing elements).
    private(set) var items: [InboxItem] = []

    /// Whether a refresh is running.
    private(set) var isRefreshing = false

    /// The latest problem per account, shown until that account's next successful refresh.
    private(set) var accountErrors: [Account.ID: AccountProblem] = [:]

    /// The latest mark-read failure, until dismissed.
    var lastError: MarkReadFailure?

    // Ignored because views observe ``items``, which follows it.
    @ObservationIgnored private var itemsByAccount: [Account.ID: [InboxItem]] = [:] {
        didSet { items = itemsByAccount.values.flatMap { $0 } }
    }
    @ObservationIgnored private var adapters: [Account.ID: any ForgeAdapter] = [:]
    /// The client ID each adapter was made with, or `nil` inside for a token or app password.
    @ObservationIgnored private var adapterClientIDs: [Account.ID: String?] = [:]
    @ObservationIgnored private let accounts: AccountStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let spotlight: SpotlightIndexer?
    @ObservationIgnored private var clearNewItemsTask: Task<Void, Never>?

    /// Creates a store for `accounts`' items.
    /// - Parameters:
    ///   - defaults: Where settings, such as ``notificationDelayKey``, are read.
    ///   - session: The session forge API requests use; tests pass one that serves canned responses.
    ///   - spotlight: Keeps the items in Spotlight, or `nil` to leave Spotlight alone.
    init(accounts: AccountStore, defaults: UserDefaults = .standard, session: URLSession = NetworkSessions.api,
         spotlight: SpotlightIndexer? = nil) {
        self.accounts = accounts
        self.defaults = defaults
        self.session = session
        self.spotlight = spotlight
    }

    // MARK: - New items

    /// Whether a refresh brought items the user hasn't seen yet. Drives the menu bar notification.
    ///
    /// An item is new when its ID isn't in ``seenItems``, or the service lists it with a newer
    /// update time than the one seen. Removed items don't count. The first refresh after launch
    /// brings everything.
    private(set) var hasNewItems = false

    /// Per account, the items the user has seen and their update times when seen.
    ///
    /// Items become seen when ``hasNewItems`` clears or the user marks them read, not when fetched,
    /// so a refresh that lands before the user looks doesn't lose the signal.
    @ObservationIgnored private(set) var seenItems: [Account.ID: SeenItems] = [:]

    /// Whether the inbox list is on screen. While it is, new items are cleared shortly after they arrive.
    var isListVisible = false {
        didSet { if isListVisible { clearNewItemsAfterDelay() } }
    }

    /// The `UserDefaults` key for how many seconds (1–10) the notification stays after the list shows new items.
    // The stored name predates this one; changing it would reset the saved setting.
    static let notificationDelayKey = "newItemsDotDelay"

    /// The default for ``notificationDelayKey``, in seconds.
    static let defaultNotificationDelay: Double = 3

    /// Clears ``hasNewItems`` after the delay set in General settings, so the notification lingers briefly
    /// to show something new arrived.
    private func clearNewItemsAfterDelay() {
        guard hasNewItems else { return }
        let seconds = defaults.object(forKey: Self.notificationDelayKey) as? Double ?? Self.defaultNotificationDelay

        clearNewItemsTask?.cancel()
        clearNewItemsTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            markAllSeen()
            hasNewItems = false
        }
    }

    /// Records every item in the list as seen at its current update time.
    private func markAllSeen() {
        for (id, items) in itemsByAccount {
            seenItems[id, default: SeenItems()].insert(items)
        }
    }

    /// Waits for a delayed clear of ``hasNewItems`` to finish, so tests needn't guess how long to sleep.
    func pendingClearCompleted() async {
        await clearNewItemsTask?.value
    }

    // MARK: - Refresh

    /// Fetches accounts' items concurrently.
    ///
    /// - Parameter ids: The accounts to fetch, or `nil` for all of them.
    /// - Returns: What happened per account fetched; empty if a refresh was already running.
    @discardableResult
    func refresh(only ids: Set<Account.ID>? = nil) async -> [Account.ID: RefreshOutcome] {
        guard !isRefreshing else { return [:] }
        isRefreshing = true
        defer { isRefreshing = false }

        syncAdapters()
        // What was already in the list; an item there at the same update time was counted then.
        let previous = Dictionary(items.map { ($0.id, $0.updatedAt) }) { a, b in max(a, b) }
        var foundNewItems = false
        var outcomes: [Account.ID: RefreshOutcome] = [:]

        // Each child task returns a message instead of the error itself, since arbitrary
        // errors aren't guaranteed to be Sendable across tasks.
        await withTaskGroup(of: (Account.ID, Outcome).self) { group in
            for (id, adapter) in adapters where ids?.contains(id) ?? true {
                group.addTask {
                    do {
                        return (id, .fetched(try await adapter.fetch()))
                    } catch {
                        Logger.Network.read.error("Couldn't fetch inbox for account \(id, privacy: .public): \(error.logDescription, privacy: .public) \(error.localizedDescription, privacy: .private)")
                        let problem = AccountProblem(message: error.localizedDescription,
                                                     requiresSignIn: (error as? SignInRequiring)?.requiresSignIn ?? false)
                        return (id, .failure(problem, retryAfter: (error as? RetryAfterProviding)?.retryAfter))
                    }
                }
            }
            for await (id, outcome) in group {
                switch outcome {
                case .fetched(let result):
                    // Only a successful fetch says what's gone; after a failure, keep everything seen.
                    seenItems[id]?.prune(keeping: result.items)
                    let seen = seenItems[id, default: SeenItems()]
                    let newCount = result.items.count { item in
                        seen.isNew(item) && previous[item.id].map { item.updatedAt > $0 } ?? true
                    }
                    if newCount > 0 {
                        Logger.Network.polling.debug("Found \(newCount) new items for account \(id, privacy: .public)")
                        foundNewItems = true
                    }
                    itemsByAccount[id] = result.items
                    if let account = accounts.accounts.first(where: { $0.id == id }) {
                        spotlight?.update(account, items: result.items)
                    }
                    accountErrors[id] = nil
                    outcomes[id] = .success(nextPollAfter: result.nextPollAfter)
                case .failure(let problem, let retryAfter):
                    accountErrors[id] = problem
                    outcomes[id] = .failure(retryAfter: retryAfter)
                }
            }
        }

        if foundNewItems {
            hasNewItems = true
            // A clear still pending from an earlier view mustn't hide these items, such as
            // after the list closed.
            clearNewItemsTask?.cancel()
            if isListVisible {
                clearNewItemsAfterDelay()
            }
        }
        return outcomes
    }

    /// The IDs of accounts that have adapters, after dropping removed accounts and adding new ones.
    var pollableAccountIDs: Set<Account.ID> {
        syncAdapters()
        return Set(adapters.keys)
    }

    /// Creates adapters for new accounts and drops removed accounts and their items.
    func syncAdapters() {
        let current = Dictionary(uniqueKeysWithValues: accounts.accounts.map { ($0.id, $0) })

        for id in adapters.keys {
            // Adding an account again, here or on another Mac, can change how it signs in, which
            // an adapter can't.
            guard let account = current[id], adapterClientIDs[id] == .some(account.oauthClientID) else {
                adapters[id] = nil
                adapterClientIDs[id] = nil
                continue
            }
        }
        for id in Set(itemsByAccount.keys).union(accountErrors.keys).union(seenItems.keys) where current[id] == nil {
            itemsByAccount[id] = nil
            accountErrors[id] = nil
            seenItems[id] = nil
        }

        spotlight?.removeAccounts(except: Set(current.keys))

        for account in current.values where adapters[account.id] == nil {
            if let adapter = makeAdapter(for: account) {
                Logger.Network.read.debug("Created \(account.kind.rawValue, privacy: .public) adapter for account \(account.id, privacy: .public)")
                adapters[account.id] = adapter
                adapterClientIDs[account.id] = .some(account.oauthClientID)
            } else {
                accountErrors[account.id] = AccountProblem(
                    message: String(localized: "\(account.kind.displayName) isn't supported yet.",
                                    comment: "Account error; the argument is a service name, e.g. \"GitLab isn't supported yet.\""),
                    requiresSignIn: false
                )
            }
        }
    }

    /// Replaces an account's adapter after the user signs in again or enters a new token.
    ///
    /// The new adapter starts with a fresh ``TokenProvider``, so nothing about the old token,
    /// such as a rejected refresh token, carries over.
    func credentialsChanged(for id: Account.ID) {
        adapters[id] = nil
        syncAdapters()
    }

    private func makeAdapter(for account: Account) -> (any ForgeAdapter)? {
        let session = session
        switch account.kind {
        case .github:
            let flow = account.oauthClientID.map {
                GitHubKit.DeviceFlow(clientID: $0, webURL: GitHubClient.webURL(forAPIBaseURL: account.baseURL), session: session)
            }
            let provider = makeTokenProvider(for: account, refresh: flow.map { flow -> TokenProvider.Refresh in
                { stored in
                    do {
                        return StoredToken(try await flow.refresh(GitHubKit.AccessToken(stored.accessToken, refreshToken: stored.refreshToken)))
                    } catch GitHubError.deviceFlow(.badRefreshToken) {
                        throw TokenRefreshError.rejected()
                    }
                }
            })
            return GitHubAdapter(account: account, session: session) {
                GitHubKit.AccessToken(try await provider.token().accessToken)
            }
        case .gitlab:
            let flow = account.oauthClientID.map {
                GitLabKit.DeviceFlow(clientID: $0, webURL: GitLabClient.webURL(forAPIBaseURL: account.baseURL), session: session)
            }
            let provider = makeTokenProvider(for: account, refresh: flow.map { flow -> TokenProvider.Refresh in
                { stored in
                    do {
                        return StoredToken(try await flow.refresh(GitLabKit.AccessToken(stored.accessToken, refreshToken: stored.refreshToken)))
                    } catch GitLabError.oauth(.invalidGrant) {
                        throw TokenRefreshError.rejected()
                    }
                }
            })
            let spotlightSettings = SpotlightSettings(defaults: defaults)
            return GitLabAdapter(account: account, session: session,
                                 needsVisibility: { spotlightSettings.needsVisibility(for: account) }) {
                GitLabKit.AccessToken(try await provider.token().accessToken)
            }
        case .gitea, .forgejo, .codeberg:
            let flow = account.oauthClientID.map {
                AuthorizationCodeFlow(clientID: $0, webURL: GiteaClient.webURL(forAPIBaseURL: account.baseURL), session: session)
            }
            let provider = makeTokenProvider(for: account, refresh: flow.map { flow -> TokenProvider.Refresh in
                { stored in
                    do {
                        return StoredToken(try await flow.refresh(GiteaKit.AccessToken(stored.accessToken, refreshToken: stored.refreshToken)))
                    } catch GiteaError.oauth(.invalidGrant, let message) {
                        throw TokenRefreshError.rejected(reason: message)
                    }
                }
            })
            return GiteaAdapter(account: account, session: session) {
                GiteaKit.AccessToken(try await provider.token().accessToken)
            }
        case .tangled:
            // The DID, which every Tangled account is added with.
            guard let did = account.userID else { return nil }
            if let clientID = account.oauthClientID {
                let tokens = OAuthServiceTokens(accountID: account.id, did: did, clientID: clientID,
                                                credentials: accounts.deviceCredentials, session: session)
                return TangledAdapter(account: account, session: session, tokens: tokens)
            }
            let provider = makeTokenProvider(for: account, refresh: nil)
            let tokens = AppPasswordServiceTokens(accountID: account.id, did: did, session: session) {
                try await provider.token().accessToken
            }
            return TangledAdapter(account: account, session: session, tokens: tokens)
        }
    }

    private func makeTokenProvider(for account: Account, refresh: TokenProvider.Refresh?) -> TokenProvider {
        TokenProvider(accountID: account.id, credentials: accounts.credentials, refresh: refresh)
    }

    // MARK: - Mark read

    /// Marks an item the user opened read, if its service does that (``AdapterCapabilities/markReadOnOpen``).
    func didOpen(_ item: InboxItem) async {
        guard adapters[item.accountID]?.capabilities.contains(.markReadOnOpen) == true else { return }
        await markRead(item)
    }

    /// Marks one item read, removing it right away and restoring it if the request fails.
    func markRead(_ item: InboxItem) async {
        Logger.UI.read.info("Mark read: item \(item.serviceID, privacy: .private(mask: .hash)) for account \(item.accountID, privacy: .public)")
        await markRead([item]) { adapter, items in
            for item in items {
                try await adapter.markRead(item)
            }
        }
    }

    /// Marks a group header's items read.
    ///
    /// Uses one repository- or account-wide call when possible; anything that arrived after
    /// the last refresh stays unread. With a type filter on, items are marked one at a time so
    /// hidden items stay unread.
    func markAllRead(in section: InboxSection, grouping: InboxGrouping, filterIsActive: Bool) async {
        Logger.UI.read.info("Mark all read: \(section.items.count) items grouped by \(grouping.rawValue, privacy: .public), filtered: \(filterIsActive)")
        await markRead(section.items) { adapter, items in
            guard let first = items.first else { return }
            let capabilities = adapter.capabilities

            switch (grouping, filterIsActive) {
            case (.account, false) where capabilities.contains(.markAllRead):
                try await adapter.markAllRead()
            case (.repository, false) where capabilities.contains(.markRepositoryRead):
                try await adapter.markRepositoryRead(fullName: first.repositoryFullName)
            default:
                for item in items {
                    try await adapter.markRead(item)
                }
            }
        }
    }

    /// Removes items optimistically, runs `operation` per account, and restores an account's
    /// items if its operation fails.
    private func markRead(
        _ items: [InboxItem],
        operation: @escaping @Sendable (any ForgeAdapter, [InboxItem]) async throws -> Void
    ) async {
        let byAccount = Dictionary(grouping: items, by: \.accountID)
        for (accountID, accountItems) in byAccount {
            let ids = Set(accountItems.map(\.id))
            itemsByAccount[accountID]?.removeAll { ids.contains($0.id) }
            // The service may still list them until the change reaches it; they aren't new then.
            seenItems[accountID, default: SeenItems()].insert(accountItems)
        }

        await withTaskGroup(of: (Account.ID, String?).self) { group in
            for (accountID, accountItems) in byAccount {
                guard let adapter = adapters[accountID] else { continue }
                group.addTask {
                    do {
                        try await operation(adapter, accountItems)
                        return (accountID, nil)
                    } catch {
                        Logger.Network.read.error("Couldn't mark \(accountItems.count) items read for account \(accountID, privacy: .public): \(error.logDescription, privacy: .public) \(error.localizedDescription, privacy: .private)")
                        return (accountID, error.localizedDescription)
                    }
                }
            }
            for await (accountID, message) in group {
                guard let message else {
                    spotlight?.markRead(byAccount[accountID, default: []].map(\.id))
                    continue
                }
                // Put back anything a refresh hasn't already brought back.
                let present = Set(itemsByAccount[accountID, default: []].map(\.id))
                itemsByAccount[accountID, default: []] += byAccount[accountID, default: []].filter { !present.contains($0.id) }
                let marksDone = adapters[accountID]?.capabilities.contains(.marksDone) == true
                lastError = MarkReadFailure(
                    accountID: accountID,
                    message: marksDone
                        ? String(localized: "Couldn't mark as done: \(message)", comment: "Inbox error for services with to-dos, such as GitLab; the argument is the underlying error message.")
                        : String(localized: "Couldn't mark as read: \(message)", comment: "Inbox error; the argument is the underlying error message.")
                )
            }
        }
    }

    // MARK: - Spotlight

    /// Applies changed Spotlight settings to the items already fetched and indexed.
    func spotlightSettingsDidChange() {
        spotlight?.settingsDidChange(accounts: accounts.accounts, items: itemsByAccount)
    }

    /// Opens an item chosen in Spotlight and marks it read, like clicking it in the inbox.
    ///
    /// Returns once that's done, since the system may quit the app soon after an intent finishes.
    /// - Parameter openURL: Opens the item's page; tests capture it instead.
    func openFromSpotlight(id: InboxItem.ID, webURL: URL, openURL: @MainActor (URL) -> Void = { ExternalBrowser.open($0) }) async {
        openURL(webURL)
        // Spotlight may have launched the app to open the item, before anything was fetched.
        syncAdapters()
        let item = items.first { $0.id == id } ?? spotlight?.unreadItem(id: id)
        if let item {
            Logger.UI.read.info("Open item \(item.serviceID, privacy: .private(mask: .hash)) for account \(item.accountID, privacy: .public) from Spotlight")
            await didOpen(item)
        }
        await spotlight?.pendingChangesCompleted()
    }

    private enum Outcome: Sendable {
        case fetched(FetchResult)
        case failure(AccountProblem, retryAfter: Duration?)
    }
}

/// Why an account's latest refresh failed.
nonisolated struct AccountProblem: Equatable, Sendable {
    /// What went wrong, e.g. "The GitHub token is invalid or was revoked."
    let message: String
    /// Whether signing in again or entering a new token would fix it.
    let requiresSignIn: Bool
}

/// A mark-read that failed, and the account it failed for.
struct MarkReadFailure: Equatable {
    /// The account whose items couldn't be marked read.
    let accountID: Account.ID
    /// Why, e.g. "Couldn't mark as done: The GitLab token needs the api scope."
    let message: String
}

/// What one account's refresh did, for ``PollEngine`` to time the next one.
nonisolated enum RefreshOutcome: Equatable, Sendable {
    /// The fetch succeeded; the server may have asked for a minimum wait.
    case success(nextPollAfter: Duration?)

    /// The fetch failed; the server may have said when to retry.
    case failure(retryAfter: Duration?)
}

// MARK: - Previews

extension InboxStore {
    /// A store already holding `items` for `accounts`' accounts, for SwiftUI previews.
    ///
    /// Each account's adapter returns its items on every refresh and never touches the network.
    /// - Parameters:
    ///   - fetchErrors: Errors shown per account; those accounts' refreshes fail with them.
    ///   - signInErrors: The accounts among `fetchErrors` whose errors need the user to sign in again.
    static func preview(accounts: AccountStore, items: [InboxItem], fetchErrors: [Account.ID: String] = [:],
                        signInErrors: Set<Account.ID> = []) -> InboxStore {
        let store = InboxStore(accounts: accounts)
        let itemsByAccount = Dictionary(grouping: items, by: \.accountID)
        for account in accounts.accounts {
            let items = itemsByAccount[account.id, default: []]
            let error = fetchErrors[account.id].map {
                AccountProblem(message: $0, requiresSignIn: signInErrors.contains(account.id))
            }
            store.adapters[account.id] = PreviewAdapter(account: account, items: items, fetchError: error)
            store.itemsByAccount[account.id] = items
            store.accountErrors[account.id] = error
        }
        return store
    }

    private actor PreviewAdapter: ForgeAdapter {
        let account: Account
        let items: [InboxItem]
        let fetchError: AccountProblem?
        nonisolated var capabilities: AdapterCapabilities { account.kind.capabilities }

        init(account: Account, items: [InboxItem], fetchError: AccountProblem?) {
            self.account = account
            self.items = items
            self.fetchError = fetchError
        }

        func fetch() async throws -> FetchResult {
            // Keeps whether it needs sign-in, since the inbox refreshes as soon as a live preview opens.
            if let fetchError { throw PreviewError(errorDescription: fetchError.message, requiresSignIn: fetchError.requiresSignIn) }
            return FetchResult(items: items, changed: false, nextPollAfter: nil)
        }
        func markRead(_ item: InboxItem) async throws {}
        func markAllRead() async throws {}
        func markRepositoryRead(fullName: String) async throws {}
    }

    private struct PreviewError: LocalizedError, SignInRequiring {
        let errorDescription: String?
        let requiresSignIn: Bool
    }
}
