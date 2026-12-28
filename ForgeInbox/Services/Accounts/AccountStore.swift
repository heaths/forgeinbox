import Foundation
import Observation
import os

/// The user's accounts, synced across Macs, with their tokens in the Keychain.
@Observable
final class AccountStore {
    /// Accounts in the order they were added.
    private(set) var accounts: [Account] = []

    /// Where tokens live.
    @ObservationIgnored let credentials: any CredentialStore

    /// Where sessions that only work on this Mac live. Never synced.
    @ObservationIgnored let deviceCredentials: any CredentialStore

    @ObservationIgnored private let settings: any SyncedSettingsStore
    @ObservationIgnored private var observer: Task<Void, Never>?

    static let accountsKey = "accounts"

    /// Creates a store. Tests and previews can leave out `deviceCredentials` to keep them in memory.
    init(settings: any SyncedSettingsStore, credentials: any CredentialStore, deviceCredentials: any CredentialStore = InMemoryCredentialStore()) {
        self.settings = settings
        self.credentials = credentials
        self.deviceCredentials = deviceCredentials
        accounts = load()

        // [weak self] avoids keeping the store alive just because this loop is waiting.
        let changes = settings.changes
        observer = Task { [weak self] in
            for await change in changes {
                guard let self else { return }
                apply(change)
            }
        }
    }

    /// Updates the accounts after iCloud changed them.
    func apply(_ change: SyncedSettingsChange) {
        switch change {
        case .server, .accountChange:
            let previous = accounts
            // Another Mac added or removed an account; if a new iCloud account has none,
            // loading seeds it with this Mac's.
            accounts = load()
            // The other Mac couldn't remove a session kept only here.
            if case .server = change {
                for account in previous where !accounts.contains(where: { $0.id == account.id }) {
                    try? deviceCredentials.removeToken(for: account.id)
                }
            }
        case .initialSync:
            // iCloud discards what this Mac wrote before its first download, so add back
            // accounts only this Mac had, such as those added before syncing worked.
            var merged = load()
            for account in accounts where !merged.contains(where: { $0.id == account.id || $0.isSameUser(as: account) }) {
                merged.append(account)
            }
            accounts = merged
            save()
        }
    }

    /// Adds an account and stores its token.
    ///
    /// If the same user on the same host is already added, it's updated in place and keeps its ID.
    /// - Parameter onThisDeviceOnly: Whether `token` only works on this Mac and mustn't sync.
    /// - Returns: The account as stored.
    @discardableResult
    func add(_ account: Account, token: String, onThisDeviceOnly: Bool = false) throws -> Account {
        var stored = account
        var updated = accounts
        if let index = updated.firstIndex(where: { $0.isSameUser(as: account) }) {
            stored = Account(id: updated[index].id, kind: account.kind, baseURL: account.baseURL, login: account.login,
                             userID: account.userID, oauthClientID: account.oauthClientID)
            updated[index] = stored
        } else {
            updated.append(stored)
        }

        // Save the token first so a synced account never points at a token that failed to save.
        let (used, unused) = onThisDeviceOnly ? (deviceCredentials, credentials) : (credentials, deviceCredentials)
        try used.setToken(token, for: stored.id)
        accounts = updated
        save()

        // Left by an earlier sign-in with the other method, such as an app password.
        do {
            try unused.removeToken(for: stored.id)
        } catch {
            Logger.UI.auth.error("Couldn't remove the replaced credential of account \(stored.id, privacy: .public): \(error.logDescription, privacy: .public)")
        }
        return stored
    }

    /// Removes an account and its token on every Mac.
    func remove(_ id: Account.ID) throws {
        try removeCredentials(for: id)
        accounts.removeAll { $0.id == id }
        save()
    }

    /// Removes every account and token.
    func removeAll() throws {
        for account in accounts {
            try removeCredentials(for: account.id)
        }
        accounts = []
        save()
    }

    private func removeCredentials(for id: Account.ID) throws {
        try credentials.removeToken(for: id)
        try deviceCredentials.removeToken(for: id)
    }

    // MARK: - Persistence

    private func load() -> [Account] {
        guard let data = settings.data(forKey: Self.accountsKey) else { return [] }
        // A newer version's format might not decode; start empty rather than crash.
        return (try? JSONDecoder().decode([Account].self, from: data)) ?? []
    }

    private func save() {
        let data = try? JSONEncoder().encode(accounts)
        settings.set(data, forKey: Self.accountsKey)
    }
}

extension Account {
    /// Whether both describe the same user on the same host.
    nonisolated func isSameUser(as other: Account) -> Bool {
        kind == other.kind && baseURL == other.baseURL && userID == other.userID
    }
}
