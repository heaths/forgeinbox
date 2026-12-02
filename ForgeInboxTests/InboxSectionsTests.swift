import Foundation
import Testing
@testable import ForgeInbox

struct InboxSectionsTests {
    let alice = Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "alice", userID: "1")
    let bob = Account(kind: .github, baseURL: URL(string: "https://ghe.example.com/api/v3")!, login: "bob", userID: "2")

    var accounts: [Account.ID: Account] { [alice.id: alice, bob.id: bob] }

    @Test func groupsByRepositoryNewestGroupFirst() {
        let items = [
            item("1", account: alice, repo: "o/a", minutesAgo: 30),
            item("2", account: alice, repo: "o/b", minutesAgo: 5),
            item("3", account: alice, repo: "o/a", minutesAgo: 1),
        ]

        let result = sections(for: items, accounts: accounts, grouping: .repository)

        #expect(result.map(\.id) == ["github.com/o/a", "github.com/o/b"])
        #expect(result[0].items.map(\.serviceID) == ["3", "1"])
        #expect(result[0].header == .repository(fullName: "o/a", service: .github))
    }

    @Test func keepsSameNamedRepositoriesOnDifferentHostsApart() {
        let items = [
            item("1", account: alice, repo: "o/r", host: "github.com", minutesAgo: 1),
            item("2", account: bob, repo: "o/r", host: "ghe.example.com", minutesAgo: 2),
        ]

        let result = sections(for: items, accounts: accounts, grouping: .repository)

        #expect(result.count == 2)
    }

    @Test func groupsByAccount() {
        let items = [
            item("1", account: bob, repo: "o/r", minutesAgo: 1),
            item("2", account: alice, repo: "o/r", minutesAgo: 2),
        ]

        let result = sections(for: items, accounts: accounts, grouping: .account)

        #expect(result.map(\.header) == [.account(bob), .account(alice)])
    }

    @Test func ungroupedIsOneHeaderlessSection() {
        let items = [item("1", account: alice, repo: "o/a", minutesAgo: 1), item("2", account: bob, repo: "o/b", minutesAgo: 2)]

        let result = sections(for: items, accounts: accounts, grouping: .none)

        #expect(result.count == 1)
        #expect(result[0].header == nil)
        #expect(result[0].items.count == 2)
    }

    @Test func filtersByKind() {
        let items = [
            item("1", account: alice, repo: "o/a", kind: .issue, minutesAgo: 1),
            item("2", account: alice, repo: "o/a", kind: .pullRequest, minutesAgo: 2),
        ]

        let result = sections(for: items, accounts: accounts, grouping: .type, filter: InboxFilter(kinds: [.pullRequest]))

        #expect(result.map(\.header) == [.type(.pullRequest)])
    }

    @Test func sortsByUpdatedByDefault() {
        let items = [
            item("1", account: alice, repo: "o/a", minutesAgo: 5, createdMinutesAgo: 10),
            item("2", account: alice, repo: "o/a", minutesAgo: 1, createdMinutesAgo: 60),
        ]

        let result = sections(for: items, accounts: accounts, grouping: .none)

        #expect(result[0].items.map(\.serviceID) == ["2", "1"])
    }

    @Test func sortsByCreatedFallingBackToUpdated() {
        let items = [
            item("1", account: alice, repo: "o/a", minutesAgo: 5, createdMinutesAgo: 10),
            item("2", account: alice, repo: "o/a", minutesAgo: 1, createdMinutesAgo: 60),
            // No created date (like a release), so it sorts by its updated date.
            item("3", account: alice, repo: "o/a", kind: .release, minutesAgo: 30),
        ]

        let result = sections(for: items, accounts: accounts, grouping: .none, sort: .createdDescending)

        #expect(result[0].items.map(\.serviceID) == ["1", "3", "2"])
    }

    @Test func ordersGroupsByCreatedWhenSortedByCreated() {
        let items = [
            item("1", account: alice, repo: "o/a", minutesAgo: 1, createdMinutesAgo: 60),
            item("2", account: alice, repo: "o/b", minutesAgo: 5, createdMinutesAgo: 10),
        ]

        let result = sections(for: items, accounts: accounts, grouping: .repository, sort: .createdDescending)

        #expect(result.map(\.id) == ["github.com/o/b", "github.com/o/a"])
    }

    @Test func noItemsMeansNoSections() {
        #expect(sections(for: [], accounts: accounts, grouping: .none).isEmpty)
    }

    @Test func filterRoundTripsThroughRawValue() {
        let filter = InboxFilter(kinds: [.issue, .release])
        #expect(InboxFilter(rawValue: filter.rawValue) == filter)
        #expect(filter.isActive)
        #expect(!InboxFilter().isActive)
    }

    // MARK: - Helpers

    func item(_ id: String, account: Account, repo: String, host: String = "github.com", kind: ItemKind = .issue, minutesAgo: Double,
              createdMinutesAgo: Double? = nil) -> InboxItem {
        InboxItem(
            accountID: account.id, serviceID: id, repositoryHost: host, repositoryFullName: repo,
            number: 1, title: "Item \(id)", kind: kind, state: .open, reason: nil, avatarURLs: [],
            updatedAt: Date(timeIntervalSinceReferenceDate: 1_000_000 - minutesAgo * 60),
            createdAt: createdMinutesAgo.map { Date(timeIntervalSinceReferenceDate: 1_000_000 - $0 * 60) },
            webURL: URL(string: "https://\(host)/\(repo)")!, unread: true
        )
    }
}
