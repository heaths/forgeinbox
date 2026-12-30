import Foundation

/// An inbox item kept in Spotlight, with what's needed to open it before anything is fetched.
nonisolated struct SpotlightEntry: Codable, Hashable, Identifiable, Sendable {
    /// The ``InboxItem/id``, also used as the Spotlight identifier.
    let id: String
    let accountID: UUID
    let serviceID: String
    let forge: ForgeKind
    let repositoryHost: String
    let repositoryFullName: String
    let number: Int?
    let title: String
    let kind: ItemKind
    let state: ItemState
    let reasonLabel: String?
    let reasonRawValue: String?
    let updatedAt: Date
    let createdAt: Date?
    let webURL: URL
    let isPrivate: Bool

    /// When the item was read or left the inbox, or `nil` while it's unread.
    var readAt: Date?

    init(_ item: InboxItem, forge: ForgeKind, readAt: Date?) {
        id = item.id
        accountID = item.accountID
        serviceID = item.serviceID
        self.forge = forge
        repositoryHost = item.repositoryHost
        repositoryFullName = item.repositoryFullName
        number = item.number
        title = item.title
        kind = item.kind
        state = item.state
        reasonLabel = item.reason?.label
        reasonRawValue = item.reason?.rawValue
        updatedAt = item.updatedAt
        createdAt = item.createdAt
        webURL = item.webURL
        isPrivate = item.isPrivate
        self.readAt = readAt
    }

    /// The inbox item, without avatars.
    var item: InboxItem {
        InboxItem(
            accountID: accountID, serviceID: serviceID, repositoryHost: repositoryHost, repositoryFullName: repositoryFullName,
            number: number, title: title, kind: kind, state: state,
            reason: reasonLabel.map { ItemReason(label: $0, rawValue: reasonRawValue ?? $0) },
            avatarURLs: [], updatedAt: updatedAt, createdAt: createdAt, webURL: webURL, unread: readAt == nil, isPrivate: isPrivate,
        )
    }

    /// The line under the title, such as "cli/cli #123 · GitHub · review requested".
    var subtitle: String {
        let place = [repositoryFullName, number.map { "#\($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        return [place, forge.displayName, reasonLabel ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Orders entries as they should be offered: unread first, then newest.
    static func isPreferred(_ a: SpotlightEntry, over b: SpotlightEntry) -> Bool {
        if (a.readAt == nil) != (b.readAt == nil) { return a.readAt == nil }
        return a.updatedAt > b.updatedAt
    }
}
