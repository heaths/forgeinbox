import Foundation
import Testing
@testable import ForgeInbox

struct TokenProviderTests {
    let accountID = UUID()
    let credentials = InMemoryCredentialStore()
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func returnsValidTokenWithoutRefreshing() async throws {
        let token = StoredToken(accessToken: "a", refreshToken: "r", expiresAt: Self.now.addingTimeInterval(3600))
        try store(token)
        let refreshes = Counter()
        let provider = makeProvider { old in await refreshes.increment(); return old }

        #expect(try await provider.token() == token)
        #expect(await refreshes.value == 0)
    }

    @Test func plainTokenNeverRefreshes() async throws {
        try credentials.setToken("glpat-x", for: accountID)
        let provider = TokenProvider(accountID: accountID, credentials: credentials, refresh: nil, now: { Self.now })

        #expect(try await provider.token() == StoredToken(accessToken: "glpat-x"))
    }

    @Test func refreshesAndSavesExpiringToken() async throws {
        try store(StoredToken(accessToken: "a_old", refreshToken: "r_old", expiresAt: Self.now))
        let new = StoredToken(accessToken: "a_new", refreshToken: "r_new", expiresAt: Self.now.addingTimeInterval(7200))
        let provider = makeProvider { old in
            #expect(old.refreshToken == "r_old")
            return new
        }

        #expect(try await provider.token() == new)
        #expect(try loadStored() == new)
    }

    @Test func concurrentCallersShareOneRefresh() async throws {
        try store(StoredToken(accessToken: "a_old", refreshToken: "r_old", expiresAt: Self.now))
        let refreshes = Counter()
        let gate = Gate()
        let provider = makeProvider { _ in
            await refreshes.increment()
            // Stay in flight until the other callers are waiting on this refresh.
            await gate.wait()
            return StoredToken(accessToken: "a_new", refreshToken: "r_new", expiresAt: Self.now.addingTimeInterval(7200))
        }

        async let a = provider.token()
        async let b = provider.token()
        async let c = provider.token()
        await gate.open(afterWaiters: 1)
        let tokens = try await [a, b, c]

        #expect(Set(tokens.map(\.accessToken)) == ["a_new"])
        #expect(await refreshes.value == 1)
    }

    @Test func usesTokenAnotherMacRefreshed() async throws {
        let stale = StoredToken(accessToken: "a_old", refreshToken: "r_old", expiresAt: Self.now)
        let synced = StoredToken(accessToken: "a_synced", refreshToken: "r_synced", expiresAt: Self.now.addingTimeInterval(7200))
        try store(stale)
        let credentials = credentials
        let accountID = accountID
        let provider = makeProvider { _ in
            // The other Mac's token syncs in while our refresh is rejected as already used.
            try credentials.setToken(synced.storageString, for: accountID)
            throw TokenRefreshError.rejected()
        }

        #expect(try await provider.token() == synced)
    }

    @Test func doesNotRetryRejectedRefreshTokenUntilANewOneSyncs() async throws {
        try store(StoredToken(accessToken: "a_old", refreshToken: "r_old", expiresAt: Self.now))
        let refreshes = Counter()
        let provider = makeProvider { _ in
            await refreshes.increment()
            throw TokenRefreshError.rejected()
        }

        await #expect(throws: TokenError.self) { try await provider.token() }
        await #expect(throws: TokenError.self) { try await provider.token() }
        #expect(await refreshes.value == 1)

        // A newer token from another Mac arrives later and is used.
        let synced = StoredToken(accessToken: "a_synced", refreshToken: "r_synced", expiresAt: Self.now.addingTimeInterval(7200))
        try store(synced)
        #expect(try await provider.token() == synced)
    }

    @Test func networkFailureKeepsRefreshToken() async throws {
        try store(StoredToken(accessToken: "a_old", refreshToken: "r_old", expiresAt: Self.now))
        let refreshes = Counter()
        let provider = makeProvider { _ in
            await refreshes.increment()
            throw URLError(.notConnectedToInternet)
        }

        await #expect(throws: URLError.self) { try await provider.token() }
        await #expect(throws: URLError.self) { try await provider.token() }
        // Offline isn't a rejection, so each poll tries again.
        #expect(await refreshes.value == 2)
    }

    @Test func expiredTokenWithoutRefreshThrows() async throws {
        try store(StoredToken(accessToken: "a_old", expiresAt: Self.now))
        let provider = TokenProvider(accountID: accountID, credentials: credentials, refresh: nil, now: { Self.now })

        await #expect(throws: TokenError.self) { try await provider.token() }
    }

    // MARK: - Helpers

    func store(_ token: StoredToken) throws {
        try credentials.setToken(token.storageString, for: accountID)
    }

    func loadStored() throws -> StoredToken? {
        try credentials.token(for: accountID).map(StoredToken.init(storageString:))
    }

    func makeProvider(_ refresh: @escaping TokenProvider.Refresh) -> TokenProvider {
        TokenProvider(accountID: accountID, credentials: credentials, refresh: refresh, now: { Self.now })
    }
}

struct StoredTokenTests {
    @Test func plainTokenRoundTripsAsPlainText() {
        let token = StoredToken(accessToken: "ghp_classic")
        #expect(token.storageString == "ghp_classic")
        #expect(StoredToken(storageString: "ghp_classic") == token)
    }

    @Test func refreshableTokenRoundTripsAsJSON() {
        let token = StoredToken(accessToken: "a", refreshToken: "r", expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(token.storageString.hasPrefix("{"))
        #expect(StoredToken(storageString: token.storageString) == token)
    }

    @Test func descriptionIsRedacted() {
        let description = String(describing: StoredToken(accessToken: "a_secret", refreshToken: "r_secret"))
        #expect(!description.contains("a_secret"))
        #expect(!description.contains("r_secret"))
    }

    @Test func needsRefreshWithinLeeway() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(!StoredToken(accessToken: "a").needsRefresh(at: now))
        #expect(StoredToken(accessToken: "a", expiresAt: now.addingTimeInterval(30)).needsRefresh(at: now))
        #expect(!StoredToken(accessToken: "a", expiresAt: now.addingTimeInterval(600)).needsRefresh(at: now))
    }
}

/// Counts calls across tasks.
private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}

/// Holds a refresh in flight until the test lets it finish.
private actor Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// Opens once `count` callers are waiting, yielding until they arrive.
    func open(afterWaiters count: Int) async {
        while waiters.count < count {
            await Task.yield()
        }
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
