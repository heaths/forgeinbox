import Foundation
import os

/// Hands out a usable token for one account, refreshing an expiring one first.
///
/// Refresh tokens are single use and the Keychain item syncs to the user's other Macs, so two
/// Macs can race to refresh the same token. The loser's refresh is rejected; it then looks for
/// the winner's token in the Keychain instead of signing out. Older refresh tokens are never
/// kept or retried: the server has already spent them.
///
/// An actor so refreshes on this Mac never overlap.
actor TokenProvider {
    /// Exchanges a token's refresh token for a new token.
    ///
    /// Throws ``TokenRefreshError/rejected(reason:)`` when the server says the refresh token is spent or
    /// revoked; any other error (such as being offline) is passed on and retried later.
    typealias Refresh = @Sendable (StoredToken) async throws -> StoredToken

    private let accountID: UUID
    private let credentials: any CredentialStore
    private let refresh: Refresh?
    private let now: @Sendable () -> Date

    /// The refresh in progress, which concurrent callers wait on instead of starting another.
    private var inFlight: Task<StoredToken, any Error>?

    /// A refresh token the server rejected, so it isn't sent again while waiting for a newer one to sync.
    private var rejectedRefreshToken: String?

    /// A refreshed token the Keychain failed to save, kept so it isn't lost.
    private var unsaved: StoredToken?

    /// Creates a provider.
    ///
    /// - Parameters:
    ///   - refresh: How to refresh, or `nil` if this account's tokens can't be refreshed, such
    ///     as a personal access token.
    ///   - now: The clock, which tests replace.
    init(accountID: UUID, credentials: any CredentialStore, refresh: Refresh?, now: @escaping @Sendable () -> Date = { .now }) {
        self.accountID = accountID
        self.credentials = credentials
        self.refresh = refresh
        self.now = now
    }

    /// Returns the stored token, refreshing and saving it first if it's about to expire.
    ///
    /// Reads the Keychain every time, so a token another Mac refreshed is used as soon as it syncs.
    /// - Throws: ``TokenError/signInRequired`` when the token expired and can't be refreshed.
    func token() async throws -> StoredToken {
        if let inFlight {
            return try await inFlight.value
        }

        let stored = try load()
        guard stored.needsRefresh(at: now()) else { return stored }
        guard let refresh, let refreshToken = stored.refreshToken, refreshToken != rejectedRefreshToken else {
            Logger.Network.auth.error("Token for account \(self.accountID, privacy: .public) expired and can't be refreshed")
            throw TokenError.signInRequired
        }

        let task = Task { try await performRefresh(of: stored, using: refresh) }
        inFlight = task
        // Clear it whether the refresh succeeds or fails, so the next call starts over.
        defer { inFlight = nil }
        return try await task.value
    }

    private func performRefresh(of stored: StoredToken, using refresh: Refresh) async throws -> StoredToken {
        do {
            let refreshed = try await OSSignposter.auth.withInterval("Refresh token", account: accountID, outcome: { _ in "Token refreshed" }) {
                try await refresh(stored)
            }
            // Save before returning: the old refresh token no longer works.
            save(refreshed)
            Logger.Network.auth.notice("Refreshed token for account \(self.accountID, privacy: .public)")
            return refreshed
        } catch TokenRefreshError.rejected(let reason) {
            // Public so a rejection can be diagnosed later; OAuth error descriptions name no user or token.
            let reason = reason ?? "no reason given"
            // Another Mac may have refreshed first and its token synced here meanwhile.
            let latest = try load()
            if latest.refreshToken != stored.refreshToken {
                Logger.Network.auth.notice("Refresh token rejected for account \(self.accountID, privacy: .public) (\(reason, privacy: .public)); using a newer synced token")
                return latest.needsRefresh(at: now()) ? try await performRefresh(of: latest, using: refresh) : latest
            }
            // Not here yet, or this Mac's refresh succeeded on the server but the reply was lost.
            // Wait for a newer token to sync rather than spend this one again.
            Logger.Network.auth.error("Refresh token rejected for account \(self.accountID, privacy: .public) (\(reason, privacy: .public)); waiting for a synced token or sign-in")
            rejectedRefreshToken = stored.refreshToken
            throw TokenError.signInRequired
        } catch {
            Logger.Network.auth.error("Couldn't refresh token for account \(self.accountID, privacy: .public): \(error.logDescription, privacy: .public) \(error.localizedDescription, privacy: .private)")
            throw error
        }
    }

    private func save(_ token: StoredToken) {
        do {
            try credentials.setToken(token.storageString, for: accountID)
            unsaved = nil
        } catch {
            Logger.Network.auth.error("Couldn't save refreshed token for account \(self.accountID, privacy: .public): \(error.logDescription, privacy: .public)")
            unsaved = token
        }
    }

    private func load() throws -> StoredToken {
        if let unsaved {
            // Retry the save; use the token either way, since the stored one is spent.
            save(unsaved)
            return unsaved
        }
        guard let stored = try credentials.token(for: accountID) else {
            Logger.Network.auth.error("No stored token for account \(self.accountID, privacy: .public)")
            throw CredentialError.missingToken
        }
        return StoredToken(storageString: stored)
    }
}

/// How a ``TokenProvider/Refresh`` closure reports that the server rejected the refresh token.
nonisolated enum TokenRefreshError: Error {
    /// The refresh token was already used, expired or was revoked.
    ///
    /// `reason` is the server's explanation, for the log.
    case rejected(reason: String? = nil)
}

/// Errors from ``TokenProvider``.
nonisolated enum TokenError: LocalizedError, SignInRequiring {
    /// The token expired and couldn't be refreshed.
    case signInRequired

    var errorDescription: String? {
        switch self {
        case .signInRequired:
            String(localized: "This account's sign-in expired. If you use Forge Inbox on another Mac, wait for iCloud Keychain to sync; otherwise sign in again.")
        }
    }

    var requiresSignIn: Bool { true }
}
