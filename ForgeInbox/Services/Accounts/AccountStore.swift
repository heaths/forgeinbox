import Foundation
import Observation

/// The user's accounts, synced across Macs, with their tokens in the Keychain.
@Observable
final class AccountStore {
    /// Accounts in the order they were added.
    private(set) var accounts: [Account] = []

    /// Where tokens live.
    @ObservationIgnored let credentials: any CredentialStore

    @ObservationIgnored private let settings: any SyncedSettingsStore
    @ObservationIgnored private var observer: Task<Void, Never>?

    static let accountsKey = "accounts"

    init(settings: any SyncedSettingsStore, credentials: any CredentialStore) {
        self.settings = settings
        self.credentials = credentials
        accounts = load()

        // Reload when another Mac adds or removes an account. [weak self] avoids keeping
        // the store alive just because this loop is waiting.
        let changes = settings.changes
        observer = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                accounts = load()
            }
        }
    }

    /// Adds an account and stores its token.
    ///
    /// If the same user on the same host is already added, it's updated in place and keeps its ID.
    /// - Returns: The account as stored.
    @discardableResult
    func add(_ account: Account, token: String) throws -> Account {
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
        try credentials.setToken(token, for: stored.id)
        accounts = updated
        save()
        return stored
    }

    /// Removes an account and its token on every Mac.
    func remove(_ id: Account.ID) throws {
        try credentials.removeToken(for: id)
        accounts.removeAll { $0.id == id }
        save()
    }

    /// Removes every account and token.
    func removeAll() throws {
        for account in accounts {
            try credentials.removeToken(for: account.id)
        }
        accounts = []
        save()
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
