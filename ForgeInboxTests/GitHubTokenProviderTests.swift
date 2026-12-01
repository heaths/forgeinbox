import Foundation
import GitHubKit
import Testing
@testable import ForgeInbox

struct GitHubTokenProviderTests {
    let accountID = UUID()
    let credentials = InMemoryCredentialStore()
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func returnsValidTokenWithoutRefreshing() async throws {
        let token = AccessToken("gho_a", expiresAt: Self.now.addingTimeInterval(3600), refreshToken: "ghr_a")
        try credentials.setToken(token.storageString, for: accountID)
        let refreshes = Counter()
        let provider = makeProvider { old in await refreshes.increment(); return old }

        #expect(try await provider.token() == token)
        #expect(await refreshes.value == 0)
    }

    @Test func refreshesAndSavesExpiringToken() async throws {
        try credentials.setToken(AccessToken("gho_old", expiresAt: Self.now, refreshToken: "ghr_old").storageString, for: accountID)
        let new = AccessToken("gho_new", expiresAt: Self.now.addingTimeInterval(28800), refreshToken: "ghr_new")
        let provider = makeProvider { _ in new }

        #expect(try await provider.token() == new)
        #expect(try credentials.token(for: accountID).map(AccessToken.init(storageString:)) == new)
    }

    @Test func concurrentCallersShareOneRefresh() async throws {
        try credentials.setToken(AccessToken("gho_old", expiresAt: Self.now, refreshToken: "ghr_old").storageString, for: accountID)
        let refreshes = Counter()
        let provider = makeProvider { _ in
            await refreshes.increment()
            // Stay in flight long enough for the other callers to arrive.
            try await Task.sleep(for: .milliseconds(50))
            return AccessToken("gho_new", expiresAt: Self.now.addingTimeInterval(28800), refreshToken: "ghr_new")
        }

        async let a = provider.token()
        async let b = provider.token()
        async let c = provider.token()
        let tokens = try await [a, b, c]

        #expect(Set(tokens.map(\.value)) == ["gho_new"])
        #expect(await refreshes.value == 1)
    }

    @Test func usesTokenAnotherMacRefreshed() async throws {
        let stale = AccessToken("gho_old", expiresAt: Self.now, refreshToken: "ghr_old")
        let synced = AccessToken("gho_synced", expiresAt: Self.now.addingTimeInterval(28800), refreshToken: "ghr_synced")
        try credentials.setToken(stale.storageString, for: accountID)
        let credentials = credentials
        let accountID = accountID
        let provider = makeProvider { _ in
            // Simulate the other Mac's token arriving while our refresh fails as "already used".
            try credentials.setToken(synced.storageString, for: accountID)
            throw GitHubError.deviceFlow(.badRefreshToken)
        }

        #expect(try await provider.token() == synced)
    }

    @Test func expiredTokenWithoutRefreshThrows() async throws {
        try credentials.setToken(AccessToken("gho_old", expiresAt: Self.now).storageString, for: accountID)
        let provider = GitHubTokenProvider(accountID: accountID, credentials: credentials, refresh: nil, now: { Self.now })

        await #expect(throws: GitHubError.self) { try await provider.token() }
    }

    @Test func readsPlainTextTokenAsNonExpiring() throws {
        let token = AccessToken(storageString: "ghp_classic")
        #expect(token.value == "ghp_classic")
        #expect(token.expiresAt == nil)
    }

    // MARK: - Helpers

    func makeProvider(_ refresh: @escaping GitHubTokenProvider.Refresh) -> GitHubTokenProvider {
        GitHubTokenProvider(accountID: accountID, credentials: credentials, refresh: refresh, now: { Self.now })
    }
}

/// Counts calls across tasks.
private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
