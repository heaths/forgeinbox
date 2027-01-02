import AppIntents
import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers

/// Puts inbox items in the system's Spotlight index.
final class CoreSpotlightIndex: SearchIndex {
    var onReindexRequest: (() -> Void)? {
        didSet { delegate.onReindexRequest = onReindexRequest }
    }

    /// How highly every item is ranked, up to 100. Only a hint: Spotlight decides the order.
    private static let rank = 90

    private let index = CSSearchableIndex(name: "inbox")
    // The index holds its delegate weakly.
    private let delegate = Delegate()
    /// Icons as PNG data, by kind and state.
    private var icons: [String: Data] = [:]

    init() {
        index.indexDelegate = delegate
    }

    func index(_ entries: [SpotlightEntry], readItemLifetime: TimeInterval) async throws {
        try await index.indexSearchableItems(entries.map {
            Self.searchableItem(for: $0, readItemLifetime: readItemLifetime, thumbnail: icon(kind: $0.kind, state: $0.state))
        })
    }

    func delete(_ ids: [String]) async throws {
        try await index.deleteSearchableItems(withIdentifiers: ids)
    }

    func deleteAll() async throws {
        try await index.deleteAllSearchableItems()
    }

    /// What Spotlight stores for an entry.
    /// - Parameter thumbnail: The icon to show, as PNG data.
    static func searchableItem(for entry: SpotlightEntry, readItemLifetime: TimeInterval, thumbnail: Data?) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .item)
        attributes.title = entry.title
        attributes.displayName = entry.title
        attributes.contentDescription = entry.subtitle
        attributes.contentModificationDate = entry.updatedAt
        // No contentURL: with it, Spotlight stops showing an item once its page is in Safari's history.
        attributes.rankingHint = NSNumber(value: rank)
        // The entity's own image doesn't show in results; this does.
        attributes.thumbnailData = thumbnail

        // A UUID, not a name or host: Spotlight nests domains at periods, so deleting "foo.org" would take "foo.org.uk" too.
        let item = CSSearchableItem(uniqueIdentifier: entry.id, domainIdentifier: entry.accountID.uuidString, attributeSet: attributes)
        // Unread items stay until they're read. The default would drop them after a month.
        item.expirationDate = entry.readAt?.addingTimeInterval(readItemLifetime) ?? .distantFuture
        // Makes choosing the result run OpenInboxItemIntent.
        item.associateAppEntity(InboxItemEntity(entry), priority: rank)
        return item
    }

    /// The item's icon as the inbox shows it.
    private func icon(kind: ItemKind, state: ItemState) -> Data? {
        let key = "\(kind.rawValue).\(state.rawValue)"
        if let icon = icons[key] { return icon }
        let renderer = ImageRenderer(content: StateIconView(kind: kind, state: state, size: 52).padding(6))
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        icons[key] = data as Data
        return data as Data
    }

    /// Passes on requests to index everything again. The system makes them on its own queue.
    private nonisolated final class Delegate: NSObject, CSSearchableIndexDelegate, @unchecked Sendable {
        @MainActor var onReindexRequest: (() -> Void)?

        func searchableIndex(_ searchableIndex: CSSearchableIndex,
                             reindexAllSearchableItemsWithAcknowledgementHandler acknowledgementHandler: @escaping () -> Void) {
            Task { @MainActor in self.onReindexRequest?() }
            acknowledgementHandler()
        }

        func searchableIndex(_ searchableIndex: CSSearchableIndex, reindexSearchableItemsWithIdentifiers identifiers: [String],
                             acknowledgementHandler: @escaping () -> Void) {
            Task { @MainActor in self.onReindexRequest?() }
            acknowledgementHandler()
        }
    }
}
