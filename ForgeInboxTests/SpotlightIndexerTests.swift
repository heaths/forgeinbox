import CoreSpotlight
import Foundation
import Testing
@testable import ForgeInbox

@MainActor
struct SpotlightIndexerTests {
    let index = FakeSearchIndex()
    let defaults = UserDefaults(suiteName: "SpotlightIndexerTests-\(UUID().uuidString)")!
    let fileURL = URL.temporaryDirectory.appending(path: "SpotlightIndexerTests-\(UUID().uuidString).json")
    let clock = Clock()
    let github = Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "alice", userID: "1")
    let enterprise = Account(kind: .github, baseURL: URL(string: "https://ghe.example.com/api/v3")!, login: "alice", userID: "1")

    final class Clock { var now = Date(timeIntervalSinceReferenceDate: 800_000_000) }

    func makeIndexer() -> SpotlightIndexer {
        SpotlightIndexer(index: index, fileURL: fileURL, defaults: defaults, now: { [clock] in clock.now })
    }

    func item(_ id: String, _ account: Account, isPrivate: Bool = false) -> InboxItem {
        InboxItem(accountID: account.id, serviceID: id, repositoryHost: account.webHost, repositoryFullName: "o/r", number: 7,
                  title: "Item \(id)", kind: .issue, state: .open, reason: ItemReason(label: "mentioned", rawValue: "mention"), avatarURLs: [],
                  updatedAt: clock.now, createdAt: nil, webURL: URL(string: "https://\(account.webHost)/o/r/issues/7")!, unread: true,
                  isPrivate: isPrivate)
    }

    func indexed(_ indexer: SpotlightIndexer) async -> Set<String> {
        await indexer.pendingChangesCompleted()
        // What Spotlight holds must always match what the app remembers.
        #expect(Set(index.entries.keys) == Set(indexer.entries.keys))
        return Set(index.entries.values.map(\.serviceID))
    }

    // MARK: - Privacy

    @Test func leavesOutPrivateAndSelfHostedItems() async {
        let indexer = makeIndexer()
        indexer.update(github, items: [item("public", github), item("private", github, isPrivate: true)])
        indexer.update(enterprise, items: [item("enterprise", enterprise)])

        #expect(await indexed(indexer) == ["public"])
    }

    @Test func eitherToggleIncludesPrivateItems() async {
        let accounts = [github, enterprise]
        let items = [github.id: [item("private", github, isPrivate: true)], enterprise.id: [item("enterprise", enterprise)]]
        let indexer = makeIndexer()

        defaults.set(true, forKey: SpotlightSettings.includesPrivateKey(for: enterprise.id))
        indexer.settingsDidChange(accounts: accounts, items: items)
        #expect(await indexed(indexer) == ["enterprise"])

        defaults.set(true, forKey: SpotlightSettings.includesPrivateKey)
        indexer.settingsDidChange(accounts: accounts, items: items)
        #expect(await indexed(indexer) == ["private", "enterprise"])

        // Turning the main one off keeps the account that opted in, even without a fetch.
        defaults.set(false, forKey: SpotlightSettings.includesPrivateKey)
        indexer.settingsDidChange(accounts: accounts, items: [:])
        #expect(await indexed(indexer) == ["enterprise"])
    }

    @Test func itemThatBecomesPrivateIsRemovedAndReturnsWhenPublic() async {
        let indexer = makeIndexer()
        indexer.update(github, items: [item("1", github)])
        indexer.update(github, items: [item("1", github, isPrivate: true)])
        #expect(await indexed(indexer).isEmpty)

        indexer.update(github, items: [item("1", github)])
        #expect(await indexed(indexer) == ["1"])
    }

    @Test func itemThatBecomesPublicStays() async {
        defaults.set(true, forKey: SpotlightSettings.includesPrivateKey)
        let indexer = makeIndexer()
        indexer.update(github, items: [item("1", github, isPrivate: true)])

        defaults.set(false, forKey: SpotlightSettings.includesPrivateKey)
        indexer.settingsDidChange(accounts: [github], items: [github.id: [item("1", github)]])

        #expect(await indexed(indexer) == ["1"])
    }

    @Test func turningOffRemovesEverything() async {
        let indexer = makeIndexer()
        indexer.update(github, items: [item("1", github)])
        defaults.set(false, forKey: SpotlightSettings.isEnabledKey)
        indexer.settingsDidChange(accounts: [github], items: [github.id: [item("1", github)]])

        #expect(await indexed(indexer).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))

        indexer.update(github, items: [item("2", github)])
        #expect(await indexed(indexer).isEmpty)
    }

    // MARK: - Read items

    @Test func readItemStaysUntilItsTimeIsUp() async {
        defaults.set(7, forKey: SpotlightSettings.readItemDaysKey)
        let indexer = makeIndexer()
        indexer.update(github, items: [item("1", github), item("2", github)])

        let second = item("2", github)
        indexer.update(github, items: [second])
        #expect(await indexed(indexer) == ["1", "2"])
        #expect(indexer.preferredEntries.map(\.serviceID) == ["2", "1"])
        #expect(indexer.unreadItem(id: "\(github.id.uuidString):1") == nil)

        clock.now += 8 * 86_400
        indexer.update(github, items: [second])
        #expect(await indexed(indexer) == ["2"])
    }

    @Test func readItemIsRemovedRightAwayWhenNotKept() async {
        defaults.set(0, forKey: SpotlightSettings.readItemDaysKey)
        let indexer = makeIndexer()
        let item = item("1", github)
        indexer.update(github, items: [item])
        indexer.markRead([item.id])

        #expect(await indexed(indexer).isEmpty)
    }

    @Test func changingHowLongToKeepUpdatesIndexedItems() async {
        let indexer = makeIndexer()
        let item = item("1", github)
        indexer.update(github, items: [item])
        indexer.markRead([item.id])
        await indexer.pendingChangesCompleted()
        #expect(index.readItemLifetime == 2_592_000.0)

        defaults.set(90, forKey: SpotlightSettings.readItemDaysKey)
        indexer.settingsDidChange(accounts: [github], items: [github.id: []])
        #expect(await indexed(indexer) == ["1"])
        #expect(index.readItemLifetime == 7_776_000.0)
    }

    // MARK: - Relaunch and repair

    @Test func remembersItemsAfterRelaunch() async throws {
        let item = item("1", github)
        let first = makeIndexer()
        first.update(github, items: [item])
        await first.pendingChangesCompleted()

        let second = makeIndexer()

        #expect(second.unreadItem(id: item.id) == item)
        let entry = try #require(second.entries(for: [item.id]).first)
        #expect(entry.subtitle == "o/r #7 · GitHub · mentioned")
    }

    @Test func skipsOnlyUnreadableSavedItems() async throws {
        let first = makeIndexer()
        let items = [item("1", github), item("2", github), item("3", github)]
        first.update(github, items: items)
        first.markRead([items[0].id])
        await first.pendingChangesCompleted()

        // As if a later version needed something this entry doesn't have.
        var saved = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [[String: Any]])
        let bad = try #require(saved.firstIndex { $0["serviceID"] as? String == "2" })
        saved[bad]["title"] = nil
        try JSONSerialization.data(withJSONObject: saved).write(to: fileURL)

        let second = makeIndexer()
        #expect(Set(second.entries.values.map(\.serviceID)) == ["1", "3"])
        #expect(second.entries[items[0].id]?.readAt == clock.now)

        // The skipped item is gone from Spotlight too, and the read one is still there.
        second.update(github, items: [items[2]])
        #expect(await indexed(second) == ["1", "3"])
    }

    @Test func unchangedInboxWritesNothing() async {
        let indexer = makeIndexer()
        let item = item("1", github)
        indexer.update(github, items: [item])
        await indexer.pendingChangesCompleted()
        let writes = index.writes

        indexer.update(github, items: [item])
        await indexer.pendingChangesCompleted()

        #expect(index.writes == writes)
    }

    @Test func startsOverAfterAFailedWrite() async {
        let indexer = makeIndexer()
        let first = item("1", github)
        index.fails = true
        indexer.update(github, items: [first])
        await indexer.pendingChangesCompleted()
        #expect(index.entries.isEmpty)

        index.fails = false
        indexer.update(github, items: [first])
        #expect(await indexed(indexer) == ["1"])
    }

    @Test func indexesEverythingAgainWhenAsked() async {
        let indexer = makeIndexer()
        indexer.update(github, items: [item("1", github)])
        await indexer.pendingChangesCompleted()
        index.entries = [:]

        index.onReindexRequest?()

        #expect(await indexed(indexer) == ["1"])
    }

    @Test func removesItemsOfRemovedAccounts() async {
        defaults.set(true, forKey: SpotlightSettings.includesPrivateKey(for: enterprise.id))
        let indexer = makeIndexer()
        indexer.update(github, items: [item("1", github)])
        indexer.update(enterprise, items: [item("2", enterprise)])

        indexer.removeAccounts(except: [github.id])

        #expect(await indexed(indexer) == ["1"])
        #expect(!SpotlightSettings(defaults: defaults).includesPrivate(for: enterprise.id))
    }

    // MARK: - Similar names and IDs

    @Test func removingAnAccountKeepsOneWhoseNameStartsTheSame() async {
        let alex = Account(kind: .tangled, baseURL: URL(string: "https://tangled.org")!, login: "alex", userID: "did:plc:a")
        let alexB = Account(kind: .tangled, baseURL: URL(string: "https://tangled.org")!, login: "alex.b", userID: "did:plc:b")
        let indexer = makeIndexer()
        indexer.update(alex, items: [item("1", alex)])
        indexer.update(alexB, items: [item("2", alexB)])

        indexer.removeAccounts(except: [alexB.id])

        #expect(await indexed(indexer) == ["2"])
    }

    @Test func removingAnItemKeepsOnesWhoseIDsStartTheSame() async {
        let indexer = makeIndexer()
        let others = [item("10", github), item("1.2", github)]
        indexer.update(github, items: [item("1", github)] + others)
        await indexer.pendingChangesCompleted()

        indexer.update(github, items: [item("1", github, isPrivate: true)] + others)

        #expect(await indexed(indexer) == ["10", "1.2"])
        #expect(index.deletedIDs == ["\(github.id.uuidString):1"])
    }

    @Test func searchableItemIsGroupedByAccountIDNotName() {
        let account = Account(kind: .tangled, baseURL: URL(string: "https://tangled.org")!, login: "alex.b", userID: "did:plc:b")
        let entry = SpotlightEntry(item("1", account), forge: account.kind, readAt: nil)

        let searchable = CoreSpotlightIndex.searchableItem(for: entry, readItemLifetime: 60, thumbnail: nil)

        #expect(searchable.uniqueIdentifier == entry.id)
        #expect(searchable.domainIdentifier == account.id.uuidString)
        // Spotlight treats a period as a nested domain.
        #expect(searchable.domainIdentifier?.contains(".") == false)
    }

    @Test func searchableItemExpiresOnlyAfterItIsRead() {
        let unread = SpotlightEntry(item("1", github), forge: .github, readAt: nil)
        let read = SpotlightEntry(item("1", github), forge: .github, readAt: clock.now)

        #expect(CoreSpotlightIndex.searchableItem(for: unread, readItemLifetime: 60, thumbnail: nil).expirationDate == .distantFuture)
        #expect(CoreSpotlightIndex.searchableItem(for: read, readItemLifetime: 60, thumbnail: nil).expirationDate == clock.now.addingTimeInterval(60))
    }
}

/// Opening items chosen in Spotlight, through real adapters on stubbed HTTP.
@MainActor
struct OpenFromSpotlightTests {
    let index = FakeSearchIndex()
    let defaults = UserDefaults(suiteName: "OpenFromSpotlightTests-\(UUID().uuidString)")!
    let fileURL = URL.temporaryDirectory.appending(path: "OpenFromSpotlightTests-\(UUID().uuidString).json")
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())

    /// A store as it is right after launch, sharing what earlier ones saved.
    func launch(_ session: URLSession) -> (InboxStore, SpotlightIndexer) {
        let indexer = SpotlightIndexer(index: index, fileURL: fileURL, defaults: defaults)
        return (InboxStore(accounts: accounts, defaults: defaults, session: session, spotlight: indexer), indexer)
    }

    @Test func opensAndMarksReadBeforeAnythingIsFetched() async throws {
        defaults.set(true, forKey: SpotlightSettings.includesPrivateKey)
        let forgejo = FakeGitea()
        forgejo.threads = [(1, "2026-12-01T10:00:00Z")]
        try accounts.add(Account(kind: .codeberg, baseURL: URL(string: "https://codeberg.org/api/v1")!, login: "alice", userID: "1"), token: "x")
        let (earlier, _) = launch(forgejo.session)
        await earlier.refresh()
        let item = try #require(earlier.items.first)

        let (store, indexer) = launch(forgejo.session)
        var opened: [URL] = []
        await store.openFromSpotlight(id: item.id, webURL: item.webURL) { opened.append($0) }

        #expect(opened == [item.webURL])
        #expect(forgejo.markedRead == [1])
        #expect(indexer.unreadItem(id: item.id) == nil)
        #expect(index.entries[item.id]?.readAt != nil)

        // Already read, so opening it again only opens it.
        await store.openFromSpotlight(id: item.id, webURL: item.webURL) { opened.append($0) }
        #expect(opened.count == 2)
        #expect(forgejo.markedRead == [1])
    }

    @Test func openingLeavesGitLabTodoPending() async throws {
        defaults.set(true, forKey: SpotlightSettings.includesPrivateKey)
        let gitlab = FakeGitLab()
        gitlab.todos = [1]
        try accounts.add(Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.com/api/v4")!, login: "alice", userID: "1"), token: "x")
        let (store, indexer) = launch(gitlab.session)
        await store.refresh()
        let item = try #require(store.items.first)

        await store.openFromSpotlight(id: item.id, webURL: item.webURL) { _ in }

        #expect(gitlab.markedDone.isEmpty)
        #expect(indexer.unreadItem(id: item.id) != nil)
    }

    @Test func removingAnAccountRemovesItsItems() async throws {
        defaults.set(true, forKey: SpotlightSettings.includesPrivateKey)
        let gitlab = FakeGitLab()
        gitlab.todos = [1, 2]
        let account = try accounts.add(Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.com/api/v4")!, login: "alice", userID: "1"), token: "x")
        let (store, indexer) = launch(gitlab.session)
        await store.refresh()
        await indexer.pendingChangesCompleted()
        #expect(index.entries.count == 2)

        try accounts.remove(account.id)
        store.syncAdapters()
        await indexer.pendingChangesCompleted()

        #expect(index.entries.isEmpty)
    }
}

/// Holds what would be in Spotlight, so tests never touch the real index.
@MainActor
final class FakeSearchIndex: SearchIndex {
    var onReindexRequest: (() -> Void)?
    var entries: [String: SpotlightEntry] = [:]
    var fails = false
    private(set) var writes = 0
    /// The IDs passed to ``delete(_:)``, in order.
    private(set) var deletedIDs: [String] = []
    private(set) var readItemLifetime: TimeInterval?

    func index(_ entries: [SpotlightEntry], readItemLifetime: TimeInterval) async throws {
        try write()
        self.readItemLifetime = readItemLifetime
        for entry in entries { self.entries[entry.id] = entry }
    }

    func delete(_ ids: [String]) async throws {
        try write()
        deletedIDs += ids
        for id in ids { entries[id] = nil }
    }

    func deleteAll() async throws {
        try write()
        entries = [:]
    }

    private func write() throws {
        writes += 1
        if fails { throw CocoaError(.fileWriteUnknown) }
    }
}
