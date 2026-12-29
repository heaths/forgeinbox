import Foundation
import os
import Testing
@testable import ForgeInbox

/// The new items notification, driven through a real ``GitHubAdapter`` against a stubbed GitHub.
@MainActor
struct InboxStoreTests {
    let github = FakeGitHub()
    let defaults = UserDefaults(suiteName: "InboxStoreTests-\(UUID().uuidString)")!
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    let account: Account

    init() throws {
        account = try accounts.add(Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "alice", userID: "1"), token: "x")
        // Short enough to keep tests fast; tests await the timer rather than sleeping.
        defaults.set(0.05, forKey: InboxStore.notificationDelayKey)
    }

    func makeStore() -> InboxStore {
        InboxStore(accounts: accounts, defaults: defaults, session: github.session)
    }

    @Test func revokedTokenNeedsSignIn() async throws {
        github.status = 401
        let store = makeStore()

        await store.refresh()

        let problem = try #require(store.accountErrors.values.first)
        #expect(problem.requiresSignIn)
    }

    @Test func serverErrorDoesNotNeedSignIn() async throws {
        github.status = 503
        let store = makeStore()

        await store.refresh()

        let problem = try #require(store.accountErrors.values.first)
        #expect(!problem.requiresSignIn)
    }

    @Test func notificationShowsForNewItemsAndClearsAfterDelayOnceViewed() async {
        github.threads = [("1", "2026-12-01T10:00:00Z")]
        let store = makeStore()

        await store.refresh()
        #expect(store.hasNewItems)

        store.isListVisible = true
        // The notification lingers until the delay passes.
        #expect(store.hasNewItems)

        await store.pendingClearCompleted()
        #expect(!store.hasNewItems)
    }

    @Test func refreshWhileOpenShowsNotificationThenClears() async {
        github.threads = [("1", "2026-12-01T10:00:00Z")]
        let store = makeStore()
        store.isListVisible = true
        await store.refresh()
        await store.pendingClearCompleted()
        #expect(!store.hasNewItems)

        github.threads = [("1", "2026-12-01T10:00:00Z"), ("2", "2026-12-01T10:05:00Z")]
        await store.refresh()
        #expect(store.hasNewItems)

        await store.pendingClearCompleted()
        #expect(!store.hasNewItems)
    }

    @Test func itemsArrivingAfterClosingKeepTheNotification() async {
        github.threads = [("1", "2026-12-01T10:00:00Z")]
        let store = makeStore()
        await store.refresh()
        store.isListVisible = true
        store.isListVisible = false

        github.threads = [("1", "2026-12-01T10:00:00Z"), ("2", "2026-12-01T10:05:00Z")]
        await store.refresh()
        await store.pendingClearCompleted()

        // The pending view covered only what the list showed before it closed.
        #expect(store.hasNewItems)
    }

    @Test func olderItemAddedWhileOpenShowsNotification() async {
        github.threads = [("1", "2026-12-01T10:05:00Z")]
        let store = makeStore()
        store.isListVisible = true
        await store.refresh()
        await store.pendingClearCompleted()

        // Marked unread on github.com: it returns with an update time older than item 1's.
        github.threads = [("1", "2026-12-01T10:05:00Z"), ("2", "2026-12-01T09:00:00Z")]
        await store.refresh()
        #expect(store.hasNewItems)

        await store.pendingClearCompleted()
        #expect(!store.hasNewItems)
    }

    @Test func itemReturningAfterLeavingIsNew() async {
        github.threads = [("1", "2026-12-01T10:00:00Z")]
        let store = makeStore()
        store.isListVisible = true
        await store.refresh()
        await store.pendingClearCompleted()

        // Read elsewhere, then marked unread again without new activity.
        github.threads = []
        await store.refresh()
        github.threads = [("1", "2026-12-01T10:00:00Z")]
        await store.refresh()

        #expect(store.hasNewItems)
    }

    @Test func removedItemsDoNotShowNotification() async {
        github.threads = [("1", "2026-12-01T10:00:00Z"), ("2", "2026-12-01T10:05:00Z")]
        let store = makeStore()
        store.isListVisible = true
        await store.refresh()
        await store.pendingClearCompleted()

        github.threads = [("1", "2026-12-01T10:00:00Z")]
        await store.refresh()

        #expect(!store.hasNewItems)
    }

    /// Refreshes with the list open and waits for the notification to clear, so `threads` are seen.
    func makeStoreHavingSeen(_ threads: [FakeGitHub.Thread]) async -> InboxStore {
        github.threads = threads
        let store = makeStore()
        store.isListVisible = true
        await store.refresh()
        await store.pendingClearCompleted()
        store.isListVisible = false
        return store
    }

    @Test func seenItemWithSameUpdateTimeIsNotNew() async {
        let store = await makeStoreHavingSeen([("1", "2026-12-01T10:00:00Z")])
        #expect(!store.hasNewItems)

        await store.refresh()

        #expect(!store.hasNewItems)
    }

    @Test func seenItemWithNewerUpdateTimeIsNew() async {
        let store = await makeStoreHavingSeen([("1", "2026-12-01T10:00:00Z")])

        github.threads = [("1", "2026-12-01T10:30:00Z")]
        await store.refresh()

        #expect(store.hasNewItems)
    }

    @Test func unseenItemIsNew() async {
        let store = await makeStoreHavingSeen([("1", "2026-12-01T10:00:00Z")])

        github.threads = [("1", "2026-12-01T10:00:00Z"), ("2", "2026-12-01T10:05:00Z")]
        await store.refresh()

        #expect(store.hasNewItems)
    }

    @Test func itemsAreSeenWhenTheNotificationClearsNotWhenFetched() async {
        github.threads = [("1", "2026-12-01T10:00:00Z")]
        let store = makeStore()
        await store.refresh()
        await store.refresh()

        // Never shown, so still unseen and still new.
        #expect(store.seenItems.isEmpty)
        #expect(store.hasNewItems)

        store.isListVisible = true
        await store.pendingClearCompleted()

        #expect(store.seenItems[account.id]?.updatedAt.keys.sorted() == ["1"])
        #expect(!store.hasNewItems)
    }

    @Test func successfulRefreshForgetsItemsNoLongerListed() async {
        let store = await makeStoreHavingSeen([("1", "2026-12-01T10:00:00Z"), ("2", "2026-12-01T10:05:00Z")])

        github.threads = [("2", "2026-12-01T10:05:00Z")]
        await store.refresh()

        #expect(store.seenItems[account.id]?.updatedAt.keys.sorted() == ["2"])
    }

    @Test func failedRefreshKeepsSeenItems() async throws {
        let store = await makeStoreHavingSeen([("1", "2026-12-01T10:00:00Z"), ("2", "2026-12-01T10:05:00Z")])
        let item = try #require(store.items.first { $0.serviceID == "1" })
        await store.markRead(item)

        github.status = 503
        await store.refresh()
        #expect(store.seenItems[account.id]?.updatedAt.keys.sorted() == ["1", "2"])

        // GitHub hasn't caught up with the mark read yet; the item is still seen.
        github.status = 200
        await store.refresh()
        #expect(!store.hasNewItems)
    }

    @Test func markedReadItemStillListedIsNotNew() async throws {
        github.threads = [("1", "2026-12-01T10:00:00Z"), ("2", "2026-12-01T10:05:00Z")]
        let store = makeStore()
        await store.refresh()
        // Marked read before the list was ever shown, so only marking it read makes it seen.
        let item = try #require(store.items.first { $0.serviceID == "1" })
        await store.markRead(item)
        #expect(github.markedRead == ["1"])

        store.isListVisible = true
        await store.pendingClearCompleted()
        #expect(!store.hasNewItems)

        await store.refresh()

        #expect(!store.hasNewItems)
    }

    @Test func removingAnAccountForgetsItsSeenItems() async throws {
        let store = await makeStoreHavingSeen([("1", "2026-12-01T10:00:00Z")])
        #expect(store.seenItems[account.id] != nil)

        try accounts.remove(account.id)
        store.syncAdapters()

        #expect(store.seenItems[account.id] == nil)
    }
}

/// Serves `GET /notifications` from ``threads`` and `PATCH /notifications/threads/{id}`; every
/// other request gets a 404, which the adapter tolerates for issue and pull request details.
nonisolated struct FakeGitHub: Sendable {
    typealias Thread = (id: String, updatedAt: String)

    /// A session whose GitHub requests this fake answers.
    let session: URLSession

    /// What the fake serves and has seen.
    private struct State {
        var threads: [Thread] = []
        var status = 200
        var headers: [String: String] = [:]
        var notificationRequests = 0
        var markedRead: [String] = []
    }

    // Copies of the lock share one value, so the session's handler (on URLSession's threads)
    // sees what tests set.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// The unread threads to return, as IDs and ISO 8601 update times.
    var threads: [Thread] {
        get { state.withLock { $0.threads } }
        nonmutating set { state.withLock { $0.threads = newValue } }
    }

    /// The status `GET /notifications` returns; anything but 200 sends an error body.
    var status: Int {
        get { state.withLock { $0.status } }
        nonmutating set { state.withLock { $0.status = newValue } }
    }

    /// Extra headers on `GET /notifications`, such as `X-Poll-Interval` or `Retry-After`.
    var headers: [String: String] {
        get { state.withLock { $0.headers } }
        nonmutating set { state.withLock { $0.headers = newValue } }
    }

    /// How many times `GET /notifications` was requested.
    var notificationRequests: Int {
        state.withLock { $0.notificationRequests }
    }

    /// Threads marked read, in order. They stay in ``threads``, as if GitHub hadn't caught up yet.
    var markedRead: [String] {
        state.withLock { $0.markedRead }
    }

    init() {
        let state = state
        session = StubURLProtocol.makeSession { request in
            let path = request.url?.path ?? ""
            if request.httpMethod == "PATCH", path.hasPrefix("/notifications/threads/") {
                state.withLock { $0.markedRead.append(String(path.split(separator: "/").last ?? "")) }
                return (.stub(request, status: 205), Data())
            }
            guard path == "/notifications" else {
                return (.stub(request, status: 404), Data(#"{"message":"Not Found"}"#.utf8))
            }
            let current = state.withLock { state in
                state.notificationRequests += 1
                return state
            }
            let headers = current.headers.merging(["Content-Type": "application/json"]) { a, _ in a }
            guard current.status == 200 else {
                return (.stub(request, status: current.status, headers: headers), Data(#"{"message":"Error"}"#.utf8))
            }
            let body = "[" + current.threads.map { Self.thread(id: $0.id, updatedAt: $0.updatedAt) }.joined(separator: ",") + "]"
            return (.stub(request, headers: headers), Data(body.utf8))
        }
    }

    private static func thread(id: String, updatedAt: String) -> String {
        """
        {
          "id": "\(id)",
          "repository": {
            "id": 1, "name": "Hello-World", "full_name": "octocat/Hello-World", "private": false,
            "html_url": "https://github.com/octocat/Hello-World",
            "owner": { "id": 1, "login": "octocat", "avatar_url": "https://avatars.githubusercontent.com/u/1" }
          },
          "subject": {
            "title": "Greetings", "type": "Issue",
            "url": "https://api.github.com/repos/octocat/Hello-World/issues/\(id)"
          },
          "reason": "comment", "unread": true, "updated_at": "\(updatedAt)",
          "url": "https://api.github.com/notifications/threads/\(id)"
        }
        """
    }
}

/// Refresh and mark read, driven through a real ``GitLabAdapter`` against a stubbed GitLab.
@MainActor
struct GitLabInboxStoreTests {
    let gitlab = FakeGitLab()
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    let account: Account

    init() throws {
        account = try accounts.add(Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.com/api/v4")!, login: "alice", userID: "1"), token: "x")
    }

    func makeStore() -> InboxStore {
        InboxStore(accounts: accounts, defaults: UserDefaults(suiteName: "GitLabInboxStoreTests-\(UUID().uuidString)")!, session: gitlab.session)
    }

    @Test func refreshShowsPendingTodos() async {
        gitlab.todos = [1, 2]
        let store = makeStore()

        await store.refresh()

        #expect(Set(store.items.map(\.serviceID)) == ["1", "2"])
        #expect(store.accountErrors.isEmpty)
        #expect(store.hasNewItems)
    }

    @Test func markReadMarksTodoDone() async throws {
        gitlab.todos = [1, 2]
        let store = makeStore()
        await store.refresh()
        let item = try #require(store.items.first { $0.serviceID == "1" })

        await store.markRead(item)

        #expect(gitlab.markedDone == [1])
        #expect(store.items.map(\.serviceID) == ["2"])
        #expect(store.lastError == nil)
    }

    @Test func openingLeavesTodoPending() async throws {
        gitlab.todos = [1]
        let store = makeStore()
        await store.refresh()
        let item = try #require(store.items.first)

        await store.didOpen(item)

        #expect(gitlab.markedDone.isEmpty)
        #expect(store.items.map(\.serviceID) == ["1"])
    }

    @Test func markAllReadLeavesTodosCreatedSinceTheFetch() async throws {
        gitlab.todos = [1, 2]
        let store = makeStore()
        await store.refresh()
        // Created on GitLab after the list was fetched.
        gitlab.todos = [1, 2, 3]

        let section = try #require(sections(for: store.items, accounts: [account.id: account], grouping: .account).first)
        await store.markAllRead(in: section, grouping: .account, filterIsActive: false)

        #expect(Set(gitlab.markedDone) == [1, 2])
        #expect(gitlab.todos == [3])
        #expect(!gitlab.bulkMarkedDone)
    }

    @Test func markReadRestoresItemWhenScopeIsMissing() async throws {
        gitlab.todos = [1]
        gitlab.markDoneStatus = 403
        let store = makeStore()
        await store.refresh()
        let item = try #require(store.items.first)

        await store.markRead(item)

        #expect(store.items.map(\.serviceID) == ["1"])
        #expect(store.lastError?.accountID == account.id)
        #expect(store.lastError?.message.contains("api") == true)
        #expect(store.lastError?.message.hasPrefix("Couldn't mark as done") == true)
    }
}

/// Serves `GET /api/v4/todos` from ``todos`` and `POST /api/v4/todos/{id}/mark_as_done`;
/// every other request gets a 404.
nonisolated struct FakeGitLab: Sendable {
    /// A session whose GitLab requests this fake answers.
    let session: URLSession

    private struct State {
        var todos: [Int] = []
        var markedDone: [Int] = []
        var bulkMarkedDone = false
        var markDoneStatus = 201
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// The pending to-do IDs to return.
    var todos: [Int] {
        get { state.withLock { $0.todos } }
        nonmutating set { state.withLock { $0.todos = newValue } }
    }

    /// The to-dos marked done one at a time, in order.
    var markedDone: [Int] {
        state.withLock { $0.markedDone }
    }

    /// Whether the mark-all endpoint was called.
    var bulkMarkedDone: Bool {
        state.withLock { $0.bulkMarkedDone }
    }

    /// The status marking one to-do done returns; 403 sends GitLab's `insufficient_scope` body.
    var markDoneStatus: Int {
        get { state.withLock { $0.markDoneStatus } }
        nonmutating set { state.withLock { $0.markDoneStatus = newValue } }
    }

    init() {
        let state = state
        session = StubURLProtocol.makeSession { request in
            let path = request.url?.path ?? ""
            let json = ["Content-Type": "application/json"]

            if request.httpMethod == "GET", path == "/api/v4/todos" {
                let ids = state.withLock { $0.todos }
                let body = "[" + ids.map(Self.todo(id:)).joined(separator: ",") + "]"
                return (.stub(request, headers: json), Data(body.utf8))
            }
            if request.httpMethod == "POST", path == "/api/v4/todos/mark_as_done" {
                state.withLock { $0.bulkMarkedDone = true; $0.todos = [] }
                return (.stub(request, status: 204), Data())
            }
            if request.httpMethod == "POST", path.hasSuffix("/mark_as_done"),
               let id = Int(path.split(separator: "/").dropLast().last ?? "") {
                let status = state.withLock { state in
                    if state.markDoneStatus == 201 {
                        state.markedDone.append(id)
                        state.todos.removeAll { $0 == id }
                    }
                    return state.markDoneStatus
                }
                let body = status == 403
                    ? #"{"error":"insufficient_scope","error_description":"The request requires higher privileges than provided by the access token.","scope":"api"}"#
                    : "{}"
                return (.stub(request, status: status, headers: json), Data(body.utf8))
            }
            return (.stub(request, status: 404, headers: json), Data(#"{"message":"404 Not found"}"#.utf8))
        }
    }

    private static func todo(id: Int) -> String {
        """
        {
          "id": \(id),
          "project": { "id": 2, "name": "cli", "path_with_namespace": "gitlab-org/cli" },
          "author": { "id": 1, "username": "root", "name": "Administrator", "avatar_url": null },
          "action_name": "mentioned",
          "target_type": "Issue",
          "target": { "id": \(id), "iid": \(id), "title": "Issue \(id)", "state": "opened" },
          "target_url": "https://gitlab.com/gitlab-org/cli/-/issues/\(id)",
          "body": "Issue \(id)",
          "state": "pending",
          "created_at": "2026-12-01T10:00:00.000Z",
          "updated_at": "2026-12-01T10:00:00.000Z"
        }
        """
    }
}

/// Refresh and mark read, driven through a real ``GiteaAdapter`` against a stubbed Forgejo.
@MainActor
struct GiteaInboxStoreTests {
    let forgejo = FakeGitea()
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    let account: Account

    init() throws {
        account = try accounts.add(Account(kind: .codeberg, baseURL: URL(string: "https://codeberg.org/api/v1")!, login: "alice", userID: "1"), token: "x")
    }

    func makeStore() -> InboxStore {
        InboxStore(accounts: accounts, defaults: UserDefaults(suiteName: "GiteaInboxStoreTests-\(UUID().uuidString)")!, session: forgejo.session)
    }

    @Test func refreshShowsUnreadThreads() async {
        forgejo.threads = [(1, "2026-12-01T10:00:00Z"), (2, "2026-12-01T10:05:00Z")]
        let store = makeStore()

        await store.refresh()

        #expect(Set(store.items.map(\.serviceID)) == ["1", "2"])
        #expect(store.accountErrors.isEmpty)
        #expect(store.hasNewItems)
    }

    @Test func usedRefreshTokenNeedsSignInAndIsNotResent() async throws {
        let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
        let expired = StoredToken(accessToken: "a", refreshToken: "r", expiresAt: .distantPast)
        try accounts.add(Account(kind: .codeberg, baseURL: URL(string: "https://codeberg.org/api/v1")!, login: "alice", userID: "1", oauthClientID: "client"),
                         token: expired.storageString)
        let store = InboxStore(accounts: accounts, defaults: UserDefaults(suiteName: UUID().uuidString)!, session: forgejo.session)

        await store.refresh()
        await store.refresh()

        let problem = try #require(store.accountErrors.values.first)
        #expect(problem.requiresSignIn)
        #expect(forgejo.refreshRequests == 1)
    }

    @Test func unchangedInboxSkipsTheFullList() async {
        forgejo.threads = [(1, "2026-12-01T10:00:00Z"), (2, "2026-12-01T10:05:00Z")]
        let store = makeStore()
        await store.refresh()

        await store.refresh()

        #expect(forgejo.fullListRequests == 1)
        #expect(forgejo.sinceRequests == 1)
        #expect(Set(store.items.map(\.serviceID)) == ["1", "2"])
    }

    @Test func threadReadElsewhereWhileAnotherArrivesIsNoticed() async {
        forgejo.threads = [(1, "2026-12-01T10:00:00Z")]
        let store = makeStore()
        await store.refresh()

        // The unread count stays at one, but it's a different thread.
        forgejo.threads = [(2, "2026-12-01T10:05:00Z")]
        await store.refresh()

        #expect(store.items.map(\.serviceID) == ["2"])
        #expect(forgejo.fullListRequests == 2)
    }

    @Test func markReadPatchesTheThread() async throws {
        forgejo.threads = [(1, "2026-12-01T10:00:00Z"), (2, "2026-12-01T10:05:00Z")]
        let store = makeStore()
        await store.refresh()
        let item = try #require(store.items.first { $0.serviceID == "1" })

        await store.markRead(item)

        #expect(forgejo.markedRead == [1])
        #expect(store.items.map(\.serviceID) == ["2"])
        #expect(store.lastError == nil)
    }

    @Test func openingMarksTheThreadRead() async throws {
        forgejo.threads = [(1, "2026-12-01T10:00:00Z")]
        let store = makeStore()
        await store.refresh()
        let item = try #require(store.items.first)

        await store.didOpen(item)

        #expect(forgejo.markedRead == [1])
        #expect(store.items.isEmpty)
    }

    @Test func markAllReadLeavesThreadsUpdatedSinceTheFetch() async throws {
        forgejo.threads = [(1, "2026-12-01T10:00:00Z"), (2, "2026-12-01T10:05:00Z")]
        let store = makeStore()
        await store.refresh()
        // Arrived on the server after the list was fetched (the fake's clock reads 10:10).
        forgejo.threads += [(3, "2026-12-01T10:15:00Z")]

        let section = try #require(sections(for: store.items, accounts: [account.id: account], grouping: .account).first)
        await store.markAllRead(in: section, grouping: .account, filterIsActive: false)

        #expect(forgejo.threads.map(\.id) == [3])
        #expect(store.lastError == nil)
    }
}

/// Serves Gitea's notifications endpoints from ``threads``: the unread count, the list (honoring
/// `since`), and marking one or all read. Every other request gets a 404. Its clock always
/// reads 2026-12-01 10:10 UTC.
nonisolated struct FakeGitea: Sendable {
    typealias Thread = (id: Int, updatedAt: String)

    /// A session whose requests this fake answers.
    let session: URLSession

    private struct State {
        var threads: [Thread] = []
        var markedRead: [Int] = []
        var fullListRequests = 0
        var sinceRequests = 0
        var refreshRequests = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// How many times a token refresh was requested. Every one is refused as already used.
    var refreshRequests: Int { state.withLock { $0.refreshRequests } }

    /// The unread threads, as IDs and ISO 8601 update times.
    var threads: [Thread] {
        get { state.withLock { $0.threads } }
        nonmutating set { state.withLock { $0.threads = newValue } }
    }

    /// Threads marked read one at a time, in order.
    var markedRead: [Int] { state.withLock { $0.markedRead } }

    /// How many times the list was requested without `since`.
    var fullListRequests: Int { state.withLock { $0.fullListRequests } }

    /// How many times the list was requested with `since`.
    var sinceRequests: Int { state.withLock { $0.sinceRequests } }

    init() {
        let state = state
        session = StubURLProtocol.makeSession { request in
            let path = request.url?.path ?? ""
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let value = { (name: String) in query.first { $0.name == name }?.value }
            let headers = ["Content-Type": "application/json", "Date": "Tue, 01 Dec 2026 10:10:00 GMT"]
            let date = { (text: String) in try? Date(text, strategy: .iso8601) }

            switch (request.httpMethod, path) {
            case ("POST", "/login/oauth/access_token"):
                state.withLock { $0.refreshRequests += 1 }
                let body = #"{"error":"unauthorized_client","error_description":"token was already used"}"#
                return (.stub(request, status: 400, headers: headers), Data(body.utf8))
            case ("GET", "/api/v1/notifications/new"):
                let count = state.withLock { $0.threads.count }
                return (.stub(request, headers: headers), Data(#"{"new": \#(count)}"#.utf8))
            case ("GET", "/api/v1/notifications"):
                let since = value("since").flatMap(date)
                let threads = state.withLock { state in
                    if since == nil { state.fullListRequests += 1 } else { state.sinceRequests += 1 }
                    return state.threads
                }
                let listed = threads.filter { thread in since.map { date(thread.updatedAt)! >= $0 } ?? true }
                let body = "[" + listed.map(Self.thread).joined(separator: ",") + "]"
                return (.stub(request, headers: headers), Data(body.utf8))
            case ("PUT", "/api/v1/notifications"):
                let cutoff = value("last_read_at").flatMap(date) ?? .distantFuture
                state.withLock { $0.threads.removeAll { date($0.updatedAt)! < cutoff } }
                return (.stub(request, status: 205, headers: headers), Data("[]".utf8))
            case ("PATCH", _) where path.hasPrefix("/api/v1/notifications/threads/"):
                let id = Int(path.split(separator: "/").last ?? "") ?? 0
                state.withLock { state in
                    state.markedRead.append(id)
                    state.threads.removeAll { $0.id == id }
                }
                return (.stub(request, status: 205, headers: headers), Data())
            default:
                return (.stub(request, status: 404, headers: headers), Data(#"{"message":"Not Found"}"#.utf8))
            }
        }
    }

    private static func thread(_ thread: Thread) -> String {
        """
        {
          "id": \(thread.id),
          "repository": {
            "id": 1, "name": "notes", "full_name": "alice/notes", "private": false,
            "html_url": "https://codeberg.org/alice/notes",
            "owner": { "id": 1, "login": "alice", "avatar_url": "https://codeberg.org/avatars/a" }
          },
          "subject": {
            "title": "Issue \(thread.id)", "type": "Issue", "state": "open",
            "url": "https://codeberg.org/api/v1/repos/alice/notes/issues/\(thread.id)",
            "html_url": "https://codeberg.org/alice/notes/issues/\(thread.id)"
          },
          "unread": true, "pinned": false, "updated_at": "\(thread.updatedAt)",
          "url": "https://codeberg.org/api/v1/notifications/threads/\(thread.id)"
        }
        """
    }
}
