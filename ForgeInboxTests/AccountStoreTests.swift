import Foundation
import Testing
@testable import ForgeInbox

@MainActor
struct AccountStoreTests {
    let settings = InMemorySettingsStore()
    let credentials = InMemoryCredentialStore()
    let account = Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "alice", userID: "1")

    @Test func addsAccountAndToken() throws {
        let store = AccountStore(settings: settings, credentials: credentials)

        let saved = try store.add(account, token: "secret")

        #expect(store.accounts == [saved])
        #expect(try credentials.token(for: saved.id) == "secret")
        // A second store reading the same settings sees the account, as another Mac would.
        #expect(AccountStore(settings: settings, credentials: credentials).accounts == [saved])
    }

    @Test func readdingSameUserKeepsIDAndReplacesToken() throws {
        let store = AccountStore(settings: settings, credentials: credentials)
        let first = try store.add(account, token: "old")

        let renamed = Account(kind: .github, baseURL: account.baseURL, login: "alice-renamed", userID: "1")
        let second = try store.add(renamed, token: "new")

        #expect(second.id == first.id)
        #expect(store.accounts.map(\.login) == ["alice-renamed"])
        #expect(try credentials.token(for: first.id) == "new")
    }

    @Test func removesAccountAndToken() throws {
        let store = AccountStore(settings: settings, credentials: credentials)
        let saved = try store.add(account, token: "secret")

        try store.remove(saved.id)

        #expect(store.accounts.isEmpty)
        #expect(try credentials.token(for: saved.id) == nil)
    }

    @Test func failedTokenSaveDoesNotAddAccount() {
        credentials.failsToSave = true
        let store = AccountStore(settings: settings, credentials: credentials)

        #expect(throws: (any Error).self) { try store.add(account, token: "secret") }
        #expect(store.accounts.isEmpty)
    }

    @Test(arguments: [
        ("ghe.example.com", "https://ghe.example.com/api/v3"),
        ("https://ghe.example.com/", "https://ghe.example.com/api/v3"),
        ("http://ghe.local:8080", "http://ghe.local:8080/api/v3"),
        ("", nil),
        ("ftp://ghe.example.com", nil),
    ])
    func parsesEnterpriseHost(input: String, expected: String?) {
        #expect(AddGitHubAccountModel.enterpriseAPIURL(from: input)?.absoluteString == expected)
    }
}

// MARK: - Test doubles

nonisolated final class InMemorySettingsStore: SyncedSettingsStore, @unchecked Sendable {
    private var values: [String: Data] = [:]
    func data(forKey key: String) -> Data? { values[key] }
    func set(_ data: Data?, forKey key: String) { values[key] = data }
    var changes: AsyncStream<Void> { AsyncStream { _ in } }
}

nonisolated final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private var tokens: [UUID: String] = [:]
    var failsToSave = false

    func token(for accountID: UUID) throws -> String? { tokens[accountID] }

    func setToken(_ token: String, for accountID: UUID) throws {
        if failsToSave { throw KeychainError(status: errSecInteractionNotAllowed) }
        tokens[accountID] = token
    }

    func removeToken(for accountID: UUID) throws { tokens[accountID] = nil }
}
