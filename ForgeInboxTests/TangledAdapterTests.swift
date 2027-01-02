import Foundation
import TangledKit
import Testing
@testable import ForgeInbox

struct TangledAdapterTests {
    let tangled = FakeTangled()
    let account = Account(kind: .tangled, baseURL: TangledClient.webURL, login: "alice.tngl.sh", userID: FakeTangled.did)

    func makeAdapter() -> TangledAdapter {
        let tokens = AppPasswordServiceTokens(accountID: account.id, did: FakeTangled.did, session: tangled.session) { "app-pass" }
        return TangledAdapter(account: account, session: tangled.session, tokens: tokens)
    }

    static func ticket(_ title: String, state: String = "open", branch: String? = nil) -> String {
        let branch = branch.map { #","targetBranch":"\#($0)""# } ?? ""
        return #"{"title":{"text":"\#(title)"},"state":"\#(state)","createdAt":"2026-12-01T00:00:00Z"\#(branch)}"#
    }

    // MARK: - Mapping

    @Test func groupsNotificationsByTicket() async throws {
        tangled.update { state in
            state.tickets = [FakeTangled.ticket(7): Self.ticket("Fix it")]
            state.entries = [
                .init(uri: "at://did:plc:b/org.tangled.feed.comment/new", type: "user_mentioned", createdAt: "2026-12-26T12:00:00Z", issue: FakeTangled.ticket(7)),
                .init(uri: FakeTangled.ticket(7), type: "issue_created", createdAt: "2026-12-26T10:00:00Z", issue: FakeTangled.ticket(7), actor: "did:plc:c"),
            ]
        }

        let result = try await makeAdapter().fetch()

        let item = try #require(result.items.first)
        #expect(result.items.count == 1)
        #expect(item.serviceID == FakeTangled.ticket(7))
        #expect(item.repositoryHost == "tangled.org")
        #expect(item.repositoryFullName == "tangled.org/core")
        #expect(item.number == 7)
        #expect(item.title == "Fix it")
        #expect(item.kind == .issue)
        #expect(item.state == .open)
        #expect(!item.isPrivate)
        #expect(item.reason == ItemReason(label: "mentioned", rawValue: "user_mentioned"))
        #expect(item.updatedAt == (try Date("2026-12-26T12:00:00Z", strategy: .iso8601)))
        #expect(item.webURL.absoluteString == "https://tangled.org/tangled.org/core/issues/7#comment-new")
        #expect(item.avatarURLs.map(\.absoluteString) == [
            "https://tangled.org/avatar/did:plc:bbbbbbbbbbbbbbbbbbbbbbbb?size=40", "https://tangled.org/avatar/did:plc:c?size=40",
        ])
    }

    @Test(arguments: [
        ("open", nil, ItemKind.issue, ItemState.open),
        ("completed", nil, .issue, .completed),
        ("closed", nil, .issue, .closed),
        ("completed", "main", .pullRequest, .merged),
        ("closed", "main", .pullRequest, .closed),
        ("paused", nil, .issue, .unknown),
    ] as [(String, String?, ItemKind, ItemState)])
    func mapsKindAndState(state: String, branch: String?, kind: ItemKind, expected: ItemState) async throws {
        let uri = FakeTangled.ticket(7)
        tangled.update {
            $0.tickets = [uri: Self.ticket("T", state: state, branch: branch)]
            $0.entries = [.init(uri: uri, issue: branch == nil ? uri : nil, pull: branch == nil ? nil : uri)]
        }

        let item = try #require(try await makeAdapter().fetch().items.first)

        #expect(item.kind == kind)
        #expect(item.state == expected)
        #expect(item.webURL.path() == (kind == .issue ? "/tangled.org/core/issues/7" : "/tangled.org/core/pulls/7/latest"))
    }

    @Test func oldFormatTicketsShowWithoutDetails() async throws {
        let old = "at://did:plc:c/sh.tangled.repo.pull/3mabcdefghi2k"
        tangled.update { $0.entries = [.init(uri: old, type: "pull_created", pull: old)] }

        let item = try #require(try await makeAdapter().fetch().items.first)

        #expect(item.title == "Pull request")
        #expect(item.number == nil)
        #expect(item.state == .unknown)
        #expect(item.webURL.absoluteString == "https://tangled.org/tangled.org/core/pulls/3mabcdefghi2k/latest")
        // One old address would fail the whole request.
        #expect(tangled.count("getTickets") == 0)
    }

    @Test func privateRepositoryLinksToItsDID() async throws {
        let repo = "did:plc:cccccccccccccccccccccccc"
        let uri = "at://\(repo)/org.tangled.track.ticket/3"
        tangled.update { $0.entries = [.init(uri: uri, issue: uri, repo: repo)] }

        let item = try #require(try await makeAdapter().fetch().items.first)

        #expect(item.repositoryFullName == repo)
        #expect(item.webURL.absoluteString == "https://tangled.org/\(repo)")
    }

    @Test func leavesOutSocialAndKeepsInvitations() async throws {
        tangled.update {
            $0.entries = [
                .init(uri: "at://did:plc:b/org.tangled.feed.star/1", type: "repo_starred", category: "social"),
                .init(uri: "invite-1", type: "org_member_invited", repo: nil, actor: FakeTangled.owner),
            ]
        }

        let items = try await makeAdapter().fetch().items

        #expect(items.map(\.serviceID) == ["invite-1"])
        #expect(items.first?.kind == .other)
        #expect(items.first?.title == "tangled.org")
        #expect(items.first?.reason?.label == "invited")
        #expect(items.first?.webURL.absoluteString == "https://tangled.org/tangled.org")
    }

    @Test func unknownTypesKeepTheirName() {
        #expect(TangledAdapter.reason(for: NotificationType(rawValue: "pull_auto_merged")).label == "pull auto merged")
        #expect(TangledAdapter.reason(for: .pullAssigned).label == "assigned")
        #expect(TangledAdapter.reason(for: .issueCreated).label == "subscribed")
        #expect(TangledAdapter.reason(for: .pullMerged).label == "state changed")
    }

    // MARK: - Fetching

    @Test func reportsWhetherAnythingChanged() async throws {
        let uri = FakeTangled.ticket(7)
        tangled.update { $0.tickets = [uri: Self.ticket("T")]; $0.entries = [.init(uri: uri, issue: uri)] }
        let adapter = makeAdapter()

        #expect(try await adapter.fetch().changed)
        #expect(try await !adapter.fetch().changed)

        // No new notification, but the issue was closed.
        tangled.update { $0.tickets = [uri: Self.ticket("T", state: "completed")] }
        let third = try await adapter.fetch()
        #expect(third.changed)
        #expect(third.items.map(\.state) == [.completed])
    }

    @Test func keepsDetailsWhenTheyCannotBeFetched() async throws {
        let uri = FakeTangled.ticket(7)
        tangled.update { $0.tickets = [uri: Self.ticket("T")]; $0.entries = [.init(uri: uri, issue: uri)] }
        let adapter = makeAdapter()
        _ = try await adapter.fetch()

        tangled.update { $0.detailsStatus = 500 }

        #expect(try await !adapter.fetch().changed)
    }

    // MARK: - Mark read

    @Test func marksOnlyTheNotificationsTheUserSaw() async throws {
        let (seven, eight) = (FakeTangled.ticket(7), FakeTangled.ticket(8))
        tangled.update {
            $0.entries = [.init(uri: "a", issue: seven), .init(uri: "b", createdAt: "2026-12-26T11:00:00Z", issue: seven), .init(uri: "c", issue: eight)]
        }
        let adapter = makeAdapter()
        let item = try #require(try await adapter.fetch().items.first { $0.serviceID == seven })

        // Another comment arrives and is fetched before the user's click on the older item.
        tangled.update { $0.entries.append(.init(uri: "d", createdAt: "2026-12-26T12:00:00Z", issue: seven)) }
        _ = try await adapter.fetch()
        try await adapter.markRead(item)

        #expect(Set(tangled.current.seen) == ["a", "b"])
        #expect(Set(try await adapter.fetch().items.map(\.serviceID)) == [seven, eight])
    }

    @Test func markAllReadSkipsWhatArrivedSinceTheFetch() async throws {
        tangled.update { $0.entries = [.init(uri: "a", issue: FakeTangled.ticket(7)), .init(uri: "b", issue: FakeTangled.ticket(8))] }
        let adapter = makeAdapter()
        _ = try await adapter.fetch()
        tangled.update { $0.entries.append(.init(uri: "c", issue: FakeTangled.ticket(9))) }

        try await adapter.markAllRead()

        #expect(Set(tangled.current.seen) == ["a", "b"])
        // One token serves every request for the method.
        #expect(tangled.count("getServiceAuth") == 2)
    }

    @Test func reportsNotificationsThatCouldNotBeMarked() async throws {
        tangled.update {
            $0.entries = [.init(uri: "a", issue: FakeTangled.ticket(7)), .init(uri: "b", issue: FakeTangled.ticket(8))]
            $0.stuck = ["b"]
        }
        let adapter = makeAdapter()
        _ = try await adapter.fetch()

        await #expect(throws: TangledError.self) { try await adapter.markAllRead() }
        #expect(tangled.current.seen == ["a"])

        // Only the one that failed is tried again.
        tangled.update { $0.stuck = [] }
        try await adapter.markAllRead()
        #expect(tangled.current.seen == ["a", "b"])
    }

    @Test func marksReadBeforeTheFirstFetch() async throws {
        tangled.update { $0.entries = [.init(uri: "a", issue: FakeTangled.ticket(7))] }
        let item = try #require(try await makeAdapter().fetch().items.first)

        try await makeAdapter().markRead(item)

        #expect(tangled.current.seen == ["a"])
    }

    // MARK: - Tokens

    @Test func replacesARejectedServiceToken() async throws {
        let adapter = makeAdapter()
        _ = try await adapter.fetch()
        tangled.update { $0.rejectedServiceTokens = ["service-2"] }

        _ = try await adapter.fetch()

        #expect(tangled.count("getServiceAuth") == 2)
        #expect(tangled.count("createSession") == 1)
    }

    @Test func persistentRejectionDoesNotAskToSignIn() async throws {
        tangled.update { $0.rejectedServiceTokens = Set((1...20).map { "service-\($0)" }) }

        await #expect { try await makeAdapter().fetch() } throws: { error in
            (error as? any SignInRequiring)?.requiresSignIn == false
        }
        #expect(tangled.count("listNotifications") == 2)
    }
}

/// Whether the store and the sign-in it starts from work together.
@MainActor
struct TangledInboxStoreTests {
    @Test func fetchesWithTheStoredAppPassword() async throws {
        let tangled = FakeTangled()
        tangled.update { $0.entries = [.init(uri: "a", issue: FakeTangled.ticket(7))] }
        let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
        let account = try accounts.add(Account(kind: .tangled, baseURL: TangledClient.webURL, login: "alice.tngl.sh", userID: FakeTangled.did), token: "app-pass")
        let store = InboxStore(accounts: accounts, defaults: UserDefaults(suiteName: UUID().uuidString)!, session: tangled.session)

        await store.refresh()

        #expect(store.items.count == 1)
        #expect(store.accountErrors.isEmpty)

        // Revoked: the store asks for a new one instead of trying it again on every poll.
        tangled.update { $0.appPassword = "other"; $0.sessionsValid = false }
        store.credentialsChanged(for: account.id)
        await store.refresh()
        await store.refresh()
        #expect(store.accountErrors[account.id]?.requiresSignIn == true)
        #expect(tangled.count("createSession") == 2)
    }

    @Test func followsAChangeOfSignInMethod() async throws {
        let tangled = FakeTangled()
        tangled.update { $0.entries = [.init(uri: "a", issue: FakeTangled.ticket(7))]; $0.oauthAccess = "access"; $0.oauthRefresh = "refresh" }
        let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
        var account = Account(kind: .tangled, baseURL: TangledClient.webURL, login: "alice.tngl.sh", userID: FakeTangled.did)
        try accounts.add(account, token: "app-pass")
        let store = InboxStore(accounts: accounts, defaults: UserDefaults(suiteName: UUID().uuidString)!, session: tangled.session)
        await store.refresh()
        #expect(tangled.count("createSession") == 1)

        // Added again with the browser, without the store being told.
        account.oauthClientID = AppConfiguration.tangledClientID
        let session = OAuthSession(did: FakeTangled.did, issuer: URL(string: "https://auth.example.com")!, accessToken: "access", refreshToken: "refresh",
                                   expiresAt: .now.addingTimeInterval(3600), scopes: AuthorizationCodeFlow.notificationScopes, key: DPoPKey())
        try accounts.add(account, token: session.storageString(), onThisDeviceOnly: true)
        tangled.update { $0.sessionsValid = false }
        await store.refresh()

        #expect(store.accountErrors.isEmpty)
        #expect(store.items.count == 1)
        #expect(tangled.count("createSession") == 1)
        #expect(tangled.count("getServiceAuth") == 2)
    }
}
