import Foundation
import os
import TangledKit
import Testing
@testable import ForgeInbox

struct AppPasswordServiceTokensTests {
    let tangled = FakeTangled()
    let password = OSAllocatedUnfairLock(initialState: "app-pass")
    let time = OSAllocatedUnfairLock(initialState: Date.now)

    func makeTokens() -> AppPasswordServiceTokens {
        AppPasswordServiceTokens(accountID: UUID(), did: FakeTangled.did, session: tangled.session, now: { [time] in time.withLock { $0 } }) { [password] in
            password.withLock { $0 }
        }
    }

    @Test func reusesTokensPerMethod() async throws {
        let tokens = makeTokens()

        let first = try await tokens.token(for: .listNotifications)
        #expect(try await tokens.token(for: .listNotifications) == first)
        #expect(try await tokens.token(for: .updateSeen) != first)

        #expect(tangled.count("createSession") == 1)
        #expect(tangled.current.passwordHosts == ["pds.example.com"])

        time.withLock { $0 += 3600 }
        #expect(try await tokens.token(for: .listNotifications) != first)
        #expect(tangled.count("createSession") == 1)
    }

    @Test func concurrentCallersShareOneSignIn() async throws {
        let tokens = makeTokens()

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask { _ = try await tokens.token(for: index.isMultiple(of: 2) ? .listNotifications : .updateSeen) }
            }
            try await group.waitForAll()
        }

        #expect(tangled.count("createSession") == 1)
        #expect(tangled.count("getServiceAuth") == 2)
    }

    @Test func refreshesAnExpiredSession() async throws {
        let tokens = makeTokens()
        let token = try await tokens.token(for: .listNotifications)
        // The first session's access token, as FakeTangled builds it.
        let claims = Data(#"{"scope":"com.atproto.appPass","n":1}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        tangled.update { $0.expiredAccess = ["e30.\(claims).sig"] }

        await tokens.discard(token, for: .listNotifications)
        _ = try await tokens.token(for: .listNotifications)

        #expect(tangled.count("refreshSession") == 1)
        #expect(tangled.count("createSession") == 1)
    }

    @Test func signsInAgainWhenTheSessionEnded() async throws {
        let tokens = makeTokens()
        let token = try await tokens.token(for: .listNotifications)
        tangled.update { $0.sessionsValid = false }

        await tokens.discard(token, for: .listNotifications)
        _ = try await tokens.token(for: .listNotifications)

        #expect(tangled.count("createSession") == 2)
    }

    @Test func doesNotResendARefusedPassword() async throws {
        password.withLock { $0 = "wrong" }
        let tokens = makeTokens()

        for _ in 0..<3 {
            await #expect { try await tokens.token(for: .listNotifications) } throws: { error in
                (error as? any SignInRequiring)?.requiresSignIn == true
            }
        }
        #expect(tangled.count("createSession") == 1)

        // A new password synced from another Mac.
        password.withLock { $0 = "app-pass" }
        _ = try await tokens.token(for: .listNotifications)
        #expect(tangled.count("createSession") == 2)
    }
}
