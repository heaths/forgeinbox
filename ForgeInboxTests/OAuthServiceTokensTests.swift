import Foundation
import os
import TangledKit
import Testing
@testable import ForgeInbox

struct OAuthServiceTokensTests {
    let tangled = FakeTangled()
    let credentials = InMemoryCredentialStore()
    let accountID = UUID()
    let time = OSAllocatedUnfairLock(initialState: Date.now)

    init() throws {
        tangled.update { $0.oauthAccess = "access-0"; $0.oauthRefresh = "refresh-0" }
        try store(makeSession("0"))
    }

    func makeSession(_ name: String) -> OAuthSession {
        OAuthSession(did: FakeTangled.did, issuer: URL(string: "https://auth.example.com")!, accessToken: "access-\(name)", refreshToken: "refresh-\(name)",
                     expiresAt: time.withLock { $0 }.addingTimeInterval(3600), scopes: AuthorizationCodeFlow.notificationScopes, key: DPoPKey())
    }

    func store(_ session: OAuthSession) throws { try credentials.setToken(session.storageString(), for: accountID) }

    func storedRefreshToken() throws -> String? {
        try credentials.token(for: accountID).map { try OAuthSession(storageString: $0).refreshToken } ?? nil
    }

    func makeTokens() -> OAuthServiceTokens {
        OAuthServiceTokens(accountID: accountID, did: FakeTangled.did, clientID: "https://app.example.com/client.json",
                           credentials: credentials, session: tangled.session, now: { [time] in time.withLock { $0 } })
    }

    @Test func reusesServiceTokensUntilTheyExpire() async throws {
        let tokens = makeTokens()

        let first = try await tokens.token(for: .listNotifications)
        #expect(try await tokens.token(for: .listNotifications) == first)
        #expect(tangled.count("getServiceAuth") == 1)
        #expect(tangled.count("token") == 0)

        await tokens.discard(first, for: .listNotifications)
        #expect(try await tokens.token(for: .listNotifications) != first)
    }

    @Test func concurrentCallersShareOneRefresh() async throws {
        let tokens = makeTokens()
        time.withLock { $0 += 7200 }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask { _ = try await tokens.token(for: index.isMultiple(of: 2) ? .listNotifications : .updateSeen) }
            }
            try await group.waitForAll()
        }

        // The fake ends the session if a refresh token is reused.
        #expect(tangled.count("token") == 1)
        #expect(try storedRefreshToken() == tangled.current.oauthRefresh)
    }

    @Test func refreshesWhenTheServerRejectsTheAccessTokenEarly() async throws {
        tangled.update { $0.oauthAccess = "changed" }

        _ = try await makeTokens().token(for: .listNotifications)

        #expect(tangled.count("token") == 1)
        #expect(try storedRefreshToken() == tangled.current.oauthRefresh)
    }

    @Test func asksToSignInWhenTheSessionEndedAndNeverRetries() async throws {
        tangled.update { $0.oauthAccess = nil; $0.oauthRefresh = nil }
        let tokens = makeTokens()

        for _ in 0..<3 {
            await #expect { try await tokens.token(for: .listNotifications) } throws: { ($0 as? any SignInRequiring)?.requiresSignIn == true }
        }
        #expect(tangled.count("token") == 1)
        #expect(try storedRefreshToken() == nil)

        // The same provider picks up a new sign-in.
        tangled.update { $0.oauthAccess = "access-new"; $0.oauthRefresh = "refresh-new" }
        try store(makeSession("new"))
        _ = try await tokens.token(for: .listNotifications)
    }

    @Test func asksToSignInWithoutASessionOnThisMac() async throws {
        try credentials.removeToken(for: accountID)

        await #expect { try await makeTokens().token(for: .listNotifications) } throws: { ($0 as? any SignInRequiring)?.requiresSignIn == true }
        #expect(tangled.count("getServiceAuth") == 0)
    }

    @Test func keepsUsingASessionItCouldNotSave() async throws {
        let tokens = makeTokens()
        time.withLock { $0 += 7200 }
        credentials.failsToSave = true
        let first = try await tokens.token(for: .listNotifications)
        #expect(try storedRefreshToken() == "refresh-0")

        // Saved as soon as the Keychain works again.
        credentials.failsToSave = false
        await tokens.discard(first, for: .listNotifications)
        time.withLock { $0 = .now }
        _ = try await tokens.token(for: .listNotifications)
        #expect(tangled.count("token") == 1)
        #expect(try storedRefreshToken() == tangled.current.oauthRefresh)
    }

    @Test func aRefreshNeverReplacesANewSignIn() async throws {
        time.withLock { $0 += 7200 }
        // The user signs in again while the refresh is on its way.
        let new = try makeSession("new").storageString()
        tangled.update { [credentials, accountID] in
            $0.otherAccess = ["access-new"]
            $0.onRefresh = { try? credentials.setToken(new, for: accountID) }
        }

        _ = try await makeTokens().token(for: .listNotifications)

        #expect(try storedRefreshToken() == "refresh-new")
        // The refreshed session, which nobody will use, was ended.
        #expect(tangled.count("revoke") == 1)
        #expect(tangled.current.oauthRefresh == nil)
    }
}
