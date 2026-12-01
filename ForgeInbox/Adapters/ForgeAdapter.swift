import Foundation

/// Fetches and updates one account's inbox items, hiding the forge's API.
///
/// Each adapter is an actor bound to one account. It keeps that account's items and
/// conditional-request validators together in memory, so a `304` always refers to
/// items it still holds.
nonisolated protocol ForgeAdapter: Actor {
    /// The account this adapter serves.
    var account: Account { get }

    /// Optional operations this adapter supports.
    var capabilities: AdapterCapabilities { get }

    /// Fetches the account's current unread items.
    func fetch() async throws -> FetchResult

    /// Marks one item read.
    func markRead(_ item: InboxItem) async throws

    /// Marks every item updated at or before `date` read.
    func markAllRead(upTo date: Date) async throws
}

/// Optional operations an adapter supports.
nonisolated struct AdapterCapabilities: OptionSet, Sendable {
    let rawValue: Int

    static let markRead = AdapterCapabilities(rawValue: 1 << 0)
    static let markAllRead = AdapterCapabilities(rawValue: 1 << 1)
    static let markRepositoryRead = AdapterCapabilities(rawValue: 1 << 2)
    static let unreadCount = AdapterCapabilities(rawValue: 1 << 3)
}

/// The outcome of ``ForgeAdapter/fetch()``.
nonisolated struct FetchResult: Sendable {
    /// All current items, whether or not anything changed.
    let items: [InboxItem]

    /// Whether the items changed since the last fetch.
    let changed: Bool

    /// The minimum wait the server asked for before the next fetch, if any.
    let nextPollAfter: Duration?
}
