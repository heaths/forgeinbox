import Foundation

/// How the inbox groups items.
nonisolated enum InboxGrouping: String, CaseIterable, Identifiable, Sendable {
    case repository, account, type, none

    var id: Self { self }

    /// The menu title.
    var title: String {
        switch self {
        case .repository: String(localized: "Repository", comment: "Group By menu item.")
        case .account: String(localized: "Account", comment: "Group By menu item.")
        case .type: String(localized: "Type", comment: "Group By menu item: group by item kind, such as issues or pull requests.")
        case .none: String(localized: "None", comment: "Group By menu item: don't group.")
        }
    }

    /// Whether group headers offer Mark All Read.
    var supportsMarkAllRead: Bool { self == .repository || self == .account }

    /// Whether group headers show the service, so rows needn't repeat it.
    var headerShowsService: Bool { self == .repository || self == .account }
}

/// How the inbox sorts items.
nonisolated enum InboxSort: String, CaseIterable, Identifiable, Sendable {
    // Declaration order is menu order. Raw values are saved, so don't rename them.
    case createdDescending
    case updatedDescending

    var id: Self { self }

    /// The menu title.
    var title: String {
        switch self {
        case .createdDescending: String(localized: "Date Created", comment: "Sort By menu item: newest created first.")
        case .updatedDescending: String(localized: "Date Modified", comment: "Sort By menu item: most recently modified first.")
        }
    }

    /// The date this sort orders an item by.
    ///
    /// Items without a created date, such as releases, use their updated date.
    func date(for item: InboxItem) -> Date {
        switch self {
        case .updatedDescending: item.updatedAt
        case .createdDescending: item.createdAt ?? item.updatedAt
        }
    }
}

/// Which item kinds the inbox shows.
///
/// `RawRepresentable` as a comma-separated string so `@AppStorage` can save it.
nonisolated struct InboxFilter: Hashable, Sendable, RawRepresentable {
    var kinds: Set<ItemKind>

    /// Creates a filter that shows every kind by default.
    init(kinds: Set<ItemKind> = Set(ItemKind.allCases)) {
        self.kinds = kinds
    }

    /// Whether any kind is hidden.
    var isActive: Bool { kinds != Set(ItemKind.allCases) }

    init?(rawValue: String) {
        kinds = Set(rawValue.split(separator: ",").compactMap { ItemKind(rawValue: String($0)) })
    }

    var rawValue: String {
        kinds.map(\.rawValue).sorted().joined(separator: ",")
    }
}

/// A group of inbox items.
nonisolated struct InboxSection: Identifiable, Hashable, Sendable {
    /// The group key.
    let id: String

    /// The header to show, or `nil` when ungrouped.
    let header: InboxSectionHeader?

    /// The group's items, already sorted.
    let items: [InboxItem]
}

/// What a section header shows.
nonisolated enum InboxSectionHeader: Hashable, Sendable {
    case repository(fullName: String, service: ForgeKind?)
    case account(Account)
    case type(ItemKind)
}

/// Filters, sorts and groups items for display.
///
/// A pure function, so new groupings or sorts only add cases here and stay easy to test.
/// Groups are ordered by their newest item by the sort's date.
nonisolated func sections(
    for items: [InboxItem],
    accounts: [Account.ID: Account],
    grouping: InboxGrouping = .repository,
    sort: InboxSort = .updatedDescending,
    filter: InboxFilter = .init()
) -> [InboxSection] {
    let sorted = items
        .filter { filter.kinds.contains($0.kind) }
        .sorted(by: comparator(for: sort))

    guard grouping != .none else {
        return sorted.isEmpty ? [] : [InboxSection(id: "all", header: nil, items: sorted)]
    }

    // Walking newest-first, the first time we see a key is that group's newest item,
    // so appending keys in first-seen order gives newest-first groups.
    var order: [String] = []
    var groups: [String: [InboxItem]] = [:]
    for item in sorted {
        let key = groupKey(for: item, grouping: grouping)
        if groups[key] == nil { order.append(key) }
        groups[key, default: []].append(item)
    }

    return order.compactMap { key in
        guard let items = groups[key], let first = items.first else { return nil }
        let header: InboxSectionHeader? = switch grouping {
        case .repository: .repository(fullName: first.repositoryFullName, service: accounts[first.accountID]?.kind)
        case .account: accounts[first.accountID].map(InboxSectionHeader.account)
        case .type: .type(first.kind)
        case .none: nil
        }
        return InboxSection(id: key, header: header, items: items)
    }
}

private nonisolated func groupKey(for item: InboxItem, grouping: InboxGrouping) -> String {
    switch grouping {
    // The host keeps same-named repositories on different forges apart.
    case .repository: "\(item.repositoryHost)/\(item.repositoryFullName)"
    case .account: item.accountID.uuidString
    case .type: item.kind.rawValue
    case .none: "all"
    }
}

private nonisolated func comparator(for sort: InboxSort) -> (InboxItem, InboxItem) -> Bool {
    // Break ties by ID so the order is stable between refreshes.
    { (sort.date(for: $0), $0.id) > (sort.date(for: $1), $1.id) }
}
