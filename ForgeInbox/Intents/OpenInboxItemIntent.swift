import AppIntents

/// An inbox item that Spotlight and Shortcuts can offer.
struct InboxItemEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Inbox Item"
    static let defaultQuery = InboxItemQuery()

    let id: String
    let title: String
    let subtitle: String
    let webURL: URL

    init(_ entry: SpotlightEntry) {
        id = entry.id
        title = entry.title
        subtitle = entry.subtitle
        webURL = entry.webURL
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)")
    }
}

/// Finds inbox items among those kept in Spotlight, so it works before anything is fetched.
struct InboxItemQuery: EntityQuery {
    @Dependency private var spotlight: SpotlightIndexer

    @MainActor func entities(for identifiers: [String]) async throws -> [InboxItemEntity] {
        spotlight.entries(for: identifiers).map(InboxItemEntity.init)
    }

    @MainActor func suggestedEntities() async throws -> [InboxItemEntity] {
        spotlight.preferredEntries.map(InboxItemEntity.init)
    }
}

/// Opens an inbox item in the browser and marks it read, if its service does that on opening.
///
/// Choosing an item in Spotlight runs this too.
struct OpenInboxItemIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Inbox Item"
    static let description = IntentDescription("Opens an item from your inbox in your browser.")

    @Parameter(title: "Item") var target: InboxItemEntity

    @Dependency private var inbox: InboxStore

    @MainActor func perform() async throws -> some IntentResult {
        await inbox.openFromSpotlight(id: target.id, webURL: target.webURL)
        return .result()
    }
}
