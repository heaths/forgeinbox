import Foundation
import os
import Testing
@testable import ForgeInbox

/// The new item dot, driven through a real ``GitHubAdapter`` against a stubbed GitHub.
@MainActor
struct InboxStoreTests {
    let github = FakeGitHub()
    let defaults = UserDefaults(suiteName: "InboxStoreTests-\(UUID().uuidString)")!
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())

    init() throws {
        _ = try accounts.add(Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "alice", userID: "1"), token: "x")
        // Short enough to keep tests fast; tests await the timer rather than sleeping.
        defaults.set(0.05, forKey: InboxStore.dotDelayKey)
    }

    func makeStore() -> InboxStore {
        InboxStore(accounts: accounts, defaults: defaults, session: github.session)
    }

    @Test func dotShowsForNewItemsAndClearsAfterDelayOnceViewed() async {
        github.threads = [("1", "2026-12-01T10:00:00Z")]
        let store = makeStore()

        await store.refresh()
        #expect(store.hasNewItems)

        store.isListVisible = true
        // The dot lingers until the delay passes.
        #expect(store.hasNewItems)

        await store.pendingClearCompleted()
        #expect(!store.hasNewItems)
    }

    @Test func refreshWhileOpenShowsDotThenClears() async {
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

    @Test func itemsArrivingAfterClosingKeepTheDot() async {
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

    @Test func olderItemAddedWhileOpenShowsDot() async {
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

    @Test func removedItemsDoNotShowDot() async {
        github.threads = [("1", "2026-12-01T10:00:00Z"), ("2", "2026-12-01T10:05:00Z")]
        let store = makeStore()
        store.isListVisible = true
        await store.refresh()
        await store.pendingClearCompleted()

        github.threads = [("1", "2026-12-01T10:00:00Z")]
        await store.refresh()

        #expect(!store.hasNewItems)
    }

    @Test func activityOnListedItemDoesNotShowDot() async {
        github.threads = [("1", "2026-12-01T10:00:00Z")]
        let store = makeStore()
        store.isListVisible = true
        await store.refresh()
        await store.pendingClearCompleted()

        github.threads = [("1", "2026-12-01T10:30:00Z")]
        await store.refresh()

        #expect(!store.hasNewItems)
    }
}

/// Serves `GET /notifications` from ``threads``; every other request gets a 404, which the
/// adapter tolerates for issue and pull request details.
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

    init() {
        let state = state
        session = StubURLProtocol.makeSession { request in
            guard request.url?.path == "/notifications" else {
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
