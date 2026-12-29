import Foundation

/// Fetches and updates one account's inbox items, hiding the forge's API.
///
/// Each adapter is an actor bound to one account. It keeps that account's items and
/// conditional-request validators together in memory, so a `304` always refers to
/// items it still holds.
nonisolated protocol ForgeAdapter: Actor {
    /// The account this adapter serves.
    var account: Account { get }

    /// What this adapter supports: its service's ``ForgeKind/capabilities``. Constant, so callers needn't await it.
    nonisolated var capabilities: AdapterCapabilities { get }

    /// Fetches the account's current unread items.
    func fetch() async throws -> FetchResult

    /// Marks one item read.
    func markRead(_ item: InboxItem) async throws

    /// Marks every item from the last fetch read. Items that changed since stay unread.
    func markAllRead() async throws

    /// Marks one repository's items from the last fetch read. Items that changed since stay unread.
    ///
    /// Only called when ``capabilities`` contains ``AdapterCapabilities/markRepositoryRead``.
    func markRepositoryRead(fullName: String) async throws
}

/// Optional operations an adapter supports, and how its service treats items.
nonisolated struct AdapterCapabilities: OptionSet, Sendable {
    let rawValue: Int

    static let markRead = AdapterCapabilities(rawValue: 1 << 0)
    static let markAllRead = AdapterCapabilities(rawValue: 1 << 1)
    static let markRepositoryRead = AdapterCapabilities(rawValue: 1 << 2)
    static let unreadCount = AdapterCapabilities(rawValue: 1 << 3)

    /// Opening an item also marks it read.
    static let markReadOnOpen = AdapterCapabilities(rawValue: 1 << 4)

    /// Marking an item read completes it on the service, so the UI says "done" instead of "read".
    static let marksDone = AdapterCapabilities(rawValue: 1 << 5)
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

/// An error that says how long to wait before trying again, such as a rate limit's reset.
nonisolated protocol RetryAfterProviding: Error {
    /// The wait the server asked for, if any.
    var retryAfter: Duration? { get }
}

/// An error that may mean the account needs a new token, such as a revoked or expired one.
nonisolated protocol SignInRequiring: Error {
    /// Whether signing in again or entering a new token would fix it.
    var requiresSignIn: Bool { get }
}
