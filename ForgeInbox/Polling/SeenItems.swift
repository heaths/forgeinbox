import Foundation

/// One account's items the user has seen, by service ID, with each item's update time when seen.
///
/// An item is new when its ID isn't here, or when the service reports a newer update time than
/// the one seen: "If the service says it's new, it's new to our app." Codable so it can be saved
/// per account later.
nonisolated struct SeenItems: Codable, Equatable, Sendable {
    /// Each seen item's update time, keyed by ``InboxItem/serviceID``.
    private(set) var updatedAt: [String: Date] = [:]

    /// Whether no items have been seen.
    var isEmpty: Bool { updatedAt.isEmpty }

    /// Whether `item` is unseen, or was updated since it was seen.
    func isNew(_ item: InboxItem) -> Bool {
        guard let seen = updatedAt[item.serviceID] else { return true }
        return item.updatedAt > seen
    }

    /// Records `items` as seen at their current update times.
    mutating func insert(_ items: some Sequence<InboxItem>) {
        for item in items {
            updatedAt[item.serviceID] = max(updatedAt[item.serviceID] ?? .distantPast, item.updatedAt)
        }
    }

    /// Forgets items the service no longer lists, so one that comes back later is new again.
    mutating func prune(keeping items: [InboxItem]) {
        let present = Set(items.map(\.serviceID))
        updatedAt = updatedAt.filter { present.contains($0.key) }
    }
}
