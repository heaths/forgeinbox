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

    @Test func deviceOnlyTokenNeverSyncs() throws {
        let device = InMemoryCredentialStore()
        let store = AccountStore(settings: settings, credentials: credentials, deviceCredentials: device)

        let saved = try store.add(account, token: "session", onThisDeviceOnly: true)
        #expect(try credentials.token(for: saved.id) == nil)
        #expect(try device.token(for: saved.id) == "session")

        // Removing the account on another Mac can't reach this Mac's session, so this Mac does it.
        settings.set(try JSONEncoder().encode([Account]()), forKey: AccountStore.accountsKey)
        store.apply(.server)
        #expect(try device.token(for: saved.id) == nil)
    }

    @Test func failedTokenSaveDoesNotAddAccount() {
        credentials.failsToSave = true
        let store = AccountStore(settings: settings, credentials: credentials)

        #expect(throws: (any Error).self) { try store.add(account, token: "secret") }
        #expect(store.accounts.isEmpty)
    }

    @Test func serverChangeReloadsAccounts() throws {
        let store = AccountStore(settings: settings, credentials: credentials)
        try store.add(account, token: "secret")

        // Another Mac removed every account.
        settings.set(try JSONEncoder().encode([Account]()), forKey: AccountStore.accountsKey)
        store.apply(.server)

        #expect(store.accounts.isEmpty)
    }

    @Test func initialSyncKeepsAccountsOnlyThisMacHad() throws {
        let store = AccountStore(settings: settings, credentials: credentials)
        let local = try store.add(account, token: "secret")
        let sameUser = Account(kind: .github, baseURL: account.baseURL, login: "alice", userID: "1")
        let other = Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.com")!, login: "bob", userID: "2")

        // iCloud's first download replaced what this Mac wrote with another Mac's list.
        settings.set(try JSONEncoder().encode([other, sameUser]), forKey: AccountStore.accountsKey)
        store.apply(.initialSync)

        #expect(store.accounts == [other, sameUser])
        #expect(!store.accounts.contains(local))

        let alone = Account(kind: .github, baseURL: URL(string: "https://ghe.example.com/api/v3")!, login: "carol", userID: "3")
        try store.add(alone, token: "secret")
        settings.set(try JSONEncoder().encode([other]), forKey: AccountStore.accountsKey)
        store.apply(.initialSync)

        #expect(store.accounts.map(\.login) == ["bob", "alice", "carol"])
        // The merged list is saved so other Macs get it too.
        #expect(AccountStore(settings: settings, credentials: credentials).accounts == store.accounts)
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

/// Runs ``AccountStore`` on ``CloudSettingsStore`` with a fake iCloud, from notification to saved list.
@MainActor
struct AccountStoreCloudSyncTests {
    let cloud = FakeCloud()
    let local = UserDefaults(suiteName: UUID().uuidString)!
    let notificationCenter = NotificationCenter()
    let credentials = InMemoryCredentialStore()
    let alice = Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "alice", userID: "1")
    let bob = Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.com")!, login: "bob", userID: "2")

    func encoded(_ accounts: [Account]) throws -> Data {
        try JSONEncoder().encode(accounts)
    }

    func decoded(_ data: Data?) throws -> [Account] {
        try JSONDecoder().decode([Account].self, from: #require(data))
    }

    /// Makes a store over this Mac's local copy, as an existing user's first launch with iCloud.
    func makeStore() -> AccountStore {
        let settings = CloudSettingsStore(cloud: cloud, local: local, notificationCenter: notificationCenter)
        return AccountStore(settings: settings, credentials: credentials)
    }

    func post(_ reason: Int) {
        notificationCenter.post(
            name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: cloud,
            userInfo: [NSUbiquitousKeyValueStoreChangeReasonKey: reason, NSUbiquitousKeyValueStoreChangedKeysKey: [AccountStore.accountsKey]]
        )
    }

    /// Runs `action`, then waits until the store has replaced its accounts.
    func waitForAccounts(of store: AccountStore, after action: () -> Void) async {
        await withCheckedContinuation { continuation in
            withObservationTracking { _ = store.accounts } onChange: { continuation.resume() }
            action()
        }
    }

    @Test func firstDownloadMergesAndUploadsLocalAccounts() async throws {
        local.set(try encoded([alice]), forKey: AccountStore.accountsKey)
        let store = makeStore()
        #expect(store.accounts == [alice])
        #expect(try decoded(cloud.values[AccountStore.accountsKey]) == [alice])

        // iCloud discarded that upload in favor of another Mac's list.
        cloud.values[AccountStore.accountsKey] = try encoded([bob])
        await waitForAccounts(of: store) { post(NSUbiquitousKeyValueStoreInitialSyncChange) }

        #expect(store.accounts == [bob, alice])
        #expect(try decoded(cloud.values[AccountStore.accountsKey]) == [bob, alice])
        #expect(try decoded(local.data(forKey: AccountStore.accountsKey)) == [bob, alice])
    }

    @Test(arguments: [NSUbiquitousKeyValueStoreServerChange, NSUbiquitousKeyValueStoreAccountChange])
    func otherChangesReplaceAccounts(reason: Int) async throws {
        local.set(try encoded([alice]), forKey: AccountStore.accountsKey)
        let store = makeStore()

        cloud.values[AccountStore.accountsKey] = try encoded([bob])
        await waitForAccounts(of: store) { post(reason) }

        #expect(store.accounts == [bob])
        #expect(try decoded(local.data(forKey: AccountStore.accountsKey)) == [bob])
    }
}
