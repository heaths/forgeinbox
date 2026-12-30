import Foundation
import os

/// Where ``SpotlightIndexer`` puts items; tests record them instead.
protocol SearchIndex: AnyObject {
    /// Called when the system lost the index and needs everything again.
    var onReindexRequest: (() -> Void)? { get set }

    /// Adds entries, replacing any with the same IDs.
    /// - Parameter readItemLifetime: How long an entry stays after it's read, in seconds.
    func index(_ entries: [SpotlightEntry], readItemLifetime: TimeInterval) async throws

    /// Removes entries by ID.
    func delete(_ ids: [String]) async throws

    /// Removes everything.
    func deleteAll() async throws
}

/// Keeps inbox items in Spotlight and remembers them so results still open after a relaunch.
///
/// ``InboxStore`` reports each successful fetch; items it no longer lists were read or are gone,
/// and stay for the time chosen in ``SpotlightSettings``. Nothing changes after a failed fetch.
final class SpotlightIndexer {
    /// The entries in Spotlight, by ID.
    private(set) var entries: [String: SpotlightEntry] = [:]

    private let index: any SearchIndex
    private let fileURL: URL?
    private let settings: SpotlightSettings
    private let now: () -> Date

    /// What the next write to the index must do beyond the entries that changed.
    private var repair: Repair?
    /// The last queued write. Each waits for the one before, so they apply in order.
    private var pending: Task<Void, Never>?

    private enum Repair {
        /// Index every entry again, since Spotlight may have dropped some.
        case reindex
        /// Also remove everything first, since Spotlight may have items not in ``entries``.
        case rebuild
    }

    /// A saved entry, or `nil` if it can't be read, so one bad entry doesn't lose the others.
    private nonisolated struct SavedEntry: Decodable {
        let entry: SpotlightEntry?

        init(from decoder: any Decoder) {
            entry = try? SpotlightEntry(from: decoder)
        }
    }

    /// The app's own list of indexed items.
    static let defaultFileURL = URL.applicationSupportDirectory.appending(path: "SpotlightItems.json")

    /// Creates an indexer and loads the entries saved earlier.
    /// - Parameters:
    ///   - fileURL: Where to save entries, or `nil` to keep them in memory.
    ///   - now: The current time; tests set it.
    init(index: any SearchIndex, fileURL: URL?, defaults: UserDefaults = .standard, now: @escaping () -> Date = { .now }) {
        self.index = index
        self.fileURL = fileURL
        self.now = now
        settings = SpotlightSettings(defaults: defaults)

        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([SavedEntry].self, from: data) {
            let readable = saved.compactMap(\.entry)
            entries = Dictionary(readable.map { ($0.id, $0) }) { _, last in last }
            // Spotlight may still have the skipped items, which nothing else would remove.
            repair = readable.count == saved.count ? .reindex : .rebuild
            if readable.count < saved.count {
                Logger.Storage.spotlight.error("Skipped \(saved.count - readable.count) unreadable saved Spotlight items")
            }
        } else {
            repair = .rebuild
        }
        index.onReindexRequest = { [weak self] in
            guard let self else { return }
            repair = repair ?? .reindex
            commit([:])
        }
    }

    // MARK: - Changes

    /// Records what an account's inbox holds after a successful fetch.
    func update(_ account: Account, items: [InboxItem]) {
        guard settings.isEnabled else {
            // Clears anything left from before it was turned off, once per launch.
            if repair != nil { removeEverything() }
            return
        }
        commit(changes(for: account, items: items))
    }

    /// Records that items were read on this Mac.
    func markRead(_ ids: [InboxItem.ID]) {
        var changed: [String: SpotlightEntry?] = [:]
        for id in ids {
            guard var entry = entries[id], entry.readAt == nil else { continue }
            entry.readAt = now()
            changed[id] = .some(entry)
        }
        guard !changed.isEmpty else { return }
        commit(changed)
    }

    /// Removes items of accounts that no longer exist.
    func removeAccounts(except ids: Set<Account.ID>) {
        let removed = entries.values.filter { !ids.contains($0.accountID) }
        guard !removed.isEmpty else { return }
        for id in Set(removed.map(\.accountID)) {
            settings.defaults.removeObject(forKey: SpotlightSettings.includesPrivateKey(for: id))
        }
        commit(Dictionary(uniqueKeysWithValues: removed.map { ($0.id, nil) }))
    }

    /// Applies changed settings to every entry, and to the items already fetched.
    /// - Parameter items: Each account's inbox. Accounts not fetched yet are left out.
    func settingsDidChange(accounts: [Account], items: [Account.ID: [InboxItem]]) {
        guard settings.isEnabled else {
            removeEverything()
            return
        }
        var changed: [String: SpotlightEntry?] = [:]
        for account in accounts {
            let update = if let items = items[account.id] {
                changes(for: account, items: items)
            } else {
                removals(for: account)
            }
            changed.merge(update) { _, new in new }
        }
        // How long read items stay is part of each indexed item.
        repair = repair ?? .reindex
        commit(changed)
    }

    private func removeEverything() {
        entries = [:]
        repair = .rebuild
        commit([:])
    }

    /// Waits for queued changes to reach Spotlight.
    func pendingChangesCompleted() async {
        await pending?.value
    }

    // MARK: - Lookup

    /// The entries with these IDs, in the same order.
    func entries(for ids: [String]) -> [SpotlightEntry] {
        ids.compactMap { entries[$0] }
    }

    /// Every entry, unread first, then newest.
    var preferredEntries: [SpotlightEntry] {
        entries.values.sorted(by: SpotlightEntry.isPreferred)
    }

    /// The item with this ID, unless it was already read.
    func unreadItem(id: String) -> InboxItem? {
        entries[id].flatMap { $0.readAt == nil ? $0.item : nil }
    }

    // MARK: - Diffing

    /// The entries to replace, or remove if `nil`, so the account's match its inbox.
    private func changes(for account: Account, items: [InboxItem]) -> [String: SpotlightEntry?] {
        var changed: [String: SpotlightEntry?] = [:]
        let listed = Set(items.map(\.id))

        for item in items {
            guard settings.allows(isPrivate: item.isPrivate, in: account) else {
                if entries[item.id] != nil { changed[item.id] = .some(nil) }
                continue
            }
            let entry = SpotlightEntry(item, forge: account.kind, readAt: item.unread ? nil : entries[item.id]?.readAt ?? now())
            if entries[item.id] != entry { changed[item.id] = .some(entry) }
        }
        for var entry in entries.values where entry.accountID == account.id && !listed.contains(entry.id) && entry.readAt == nil {
            entry.readAt = now()
            changed[entry.id] = .some(entry)
        }
        // Listed items were checked above with what the service says now.
        return changed.merging(removals(for: account).filter { !listed.contains($0.key) }) { _, removal in removal }
    }

    /// The account's entries the settings no longer allow.
    private func removals(for account: Account) -> [String: SpotlightEntry?] {
        let removed = entries.values.filter { $0.accountID == account.id && !settings.allows(isPrivate: $0.isPrivate, in: account) }
        return Dictionary(uniqueKeysWithValues: removed.map { ($0.id, nil) })
    }

    // MARK: - Writing

    /// Applies changes to ``entries``, saves them and queues the same changes for Spotlight.
    private func commit(_ changed: [String: SpotlightEntry?]) {
        var updated: [SpotlightEntry] = []
        var deleted: Set<String> = []
        for (id, entry) in changed {
            entries[id] = entry
            if let entry { updated.append(entry) } else { deleted.insert(id) }
        }

        let lifetime = settings.readItemLifetime
        let cutoff = now().addingTimeInterval(-lifetime)
        for entry in entries.values {
            if let readAt = entry.readAt, readAt <= cutoff {
                entries[entry.id] = nil
                deleted.insert(entry.id)
            }
        }
        updated.removeAll { deleted.contains($0.id) }

        let repair = repair
        self.repair = nil
        if repair != nil { updated = Array(entries.values) }
        guard repair != nil || !updated.isEmpty || !deleted.isEmpty else { return }
        save()

        let previous = pending
        let index = index
        pending = Task {
            await previous?.value
            do {
                if repair == .rebuild {
                    try await index.deleteAll()
                } else if !deleted.isEmpty {
                    try await index.delete(Array(deleted))
                }
                if !updated.isEmpty {
                    try await index.index(updated, readItemLifetime: lifetime)
                }
                Logger.Storage.spotlight.debug("Indexed \(updated.count) and removed \(deleted.count) items")
            } catch {
                // Start over with the next change, since it's unknown what was applied.
                self.repair = .rebuild
                Logger.Storage.spotlight.error("Couldn't update Spotlight: \(error.logDescription, privacy: .public)")
            }
        }
    }

    /// Saves the entries, or deletes the file when there are none so no titles stay on disk.
    private func save() {
        guard let fileURL else { return }
        do {
            if entries.isEmpty {
                if FileManager.default.fileExists(atPath: fileURL.path) { try FileManager.default.removeItem(at: fileURL) }
            } else {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(Array(entries.values)).write(to: fileURL, options: .atomic)
            }
        } catch {
            Logger.Storage.spotlight.error("Couldn't save Spotlight items: \(error.logDescription, privacy: .public)")
        }
    }
}
