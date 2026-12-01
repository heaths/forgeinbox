import Foundation
import GitHubKit

/// Hands out a usable token for one GitHub account, refreshing an expiring one first.
///
/// An actor so refreshes never overlap. GitHub's refresh tokens are single use: a second,
/// concurrent refresh with the same token would fail and could leave the account signed out.
actor GitHubTokenProvider {
    /// Exchanges a token's refresh token for a new token.
    typealias Refresh = @Sendable (AccessToken) async throws -> AccessToken

    private let accountID: UUID
    private let credentials: any CredentialStore
    private let refresh: Refresh?
    private let now: @Sendable () -> Date

    /// The refresh in progress, which concurrent callers wait on instead of starting another.
    private var inFlight: Task<AccessToken, any Error>?

    /// Creates a provider.
    ///
    /// - Parameters:
    ///   - refresh: How to refresh, or `nil` if this account's tokens can't be refreshed
    ///     (for example, no OAuth app is configured for its host).
    ///   - now: The clock, which tests replace.
    init(accountID: UUID, credentials: any CredentialStore, refresh: Refresh?, now: @escaping @Sendable () -> Date = { .now }) {
        self.accountID = accountID
        self.credentials = credentials
        self.refresh = refresh
        self.now = now
    }

    /// Returns the stored token, refreshing and saving it first if it's about to expire.
    func token() async throws -> AccessToken {
        if let inFlight {
            return try await inFlight.value
        }

        let stored = try load()
        guard stored.isExpired(at: now()) else { return stored }
        guard let refresh, stored.canRefresh(at: now()) else {
            throw GitHubError.deviceFlow(.badRefreshToken)
        }

        let task = Task { try await performRefresh(of: stored, using: refresh) }
        inFlight = task
        // Clear it whether the refresh succeeds or fails, so the next call starts over.
        defer { inFlight = nil }
        return try await task.value
    }

    private func performRefresh(of stored: AccessToken, using refresh: Refresh) async throws -> AccessToken {
        do {
            let refreshed = try await refresh(stored)
            // Save before returning: the old refresh token no longer works.
            try credentials.setToken(refreshed.storageString, for: accountID)
            return refreshed
        } catch GitHubError.deviceFlow(.badRefreshToken) {
            // Another Mac may have refreshed first and its new token synced here. Use that
            // one if so, rather than signing this Mac out.
            let latest = try load()
            if latest.refreshToken != stored.refreshToken, !latest.isExpired(at: now()) {
                return latest
            }
            throw GitHubError.deviceFlow(.badRefreshToken)
        }
    }

    private func load() throws -> AccessToken {
        guard let stored = try credentials.token(for: accountID) else { throw CredentialError.missingToken }
        return AccessToken(storageString: stored)
    }
}
