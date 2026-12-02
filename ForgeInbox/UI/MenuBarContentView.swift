import AppKit
import SwiftUI

/// The window shown from the menu bar icon: problems, the inbox list and the toolbar.
struct MenuBarContentView: View {
    @Environment(AccountStore.self) private var accountStore
    @Environment(InboxStore.self) private var inbox
    @Environment(PollEngine.self) private var pollEngine
    @Environment(\.openWindow) private var openWindow
    // True while the menu bar window is open and focused, so each opening clears the new-item dot.
    @Environment(\.appearsActive) private var appearsActive
    // Closes the menu bar window, which is transient like a menu.
    @Environment(\.dismiss) private var dismiss

    // Saved per Mac and applied to every account.
    @AppStorage("grouping") private var grouping: InboxGrouping = .repository
    @AppStorage("sort") private var sort: InboxSort = .updatedDescending
    @AppStorage("filter") private var filter = InboxFilter()

    var body: some View {
        VStack(spacing: 0) {
            banners
            content
                .frame(maxHeight: .infinity)
            Divider()
            InboxToolbar(grouping: $grouping, sort: $sort, filter: $filter)
        }
        .frame(width: 480, height: 560)
        .task { await pollEngine.poll(.inboxOpened) }
        .onChange(of: appearsActive, initial: true) {
            inbox.isListVisible = appearsActive
        }
        // Accounts can change in Settings or on another Mac.
        .onChange(of: accountStore.accounts) {
            Task { await pollEngine.poll(.accountsChanged) }
        }
    }

    private var accountsByID: [Account.ID: Account] {
        Dictionary(uniqueKeysWithValues: accountStore.accounts.map { ($0.id, $0) })
    }

    @ViewBuilder
    private var content: some View {
        let accounts = accountsByID
        let grouped = sections(for: inbox.items, accounts: accounts, grouping: grouping, sort: sort, filter: filter)

        if accountStore.accounts.isEmpty {
            ContentUnavailableView {
                Label("No Accounts", systemImage: "tray")
            } description: {
                Text("Add a GitHub account to see your notifications here.")
            } actions: {
                Button("Add Account…") {
                    dismiss()
                    NSApplication.shared.activate()
                    openWindow(id: WindowID.addAccount)
                }
            }
        } else if grouped.isEmpty {
            if inbox.isRefreshing && inbox.items.isEmpty {
                ProgressView()
            } else if filter.isActive && !inbox.items.isEmpty {
                ContentUnavailableView("No Matching Items", systemImage: "line.3.horizontal.decrease.circle",
                                       description: Text("Change the filter to see more."))
            } else {
                ContentUnavailableView("All Caught Up", systemImage: "checkmark.circle",
                                       description: Text("There are no unread items."))
            }
        } else {
            InboxListView(sections: grouped, accounts: accounts, grouping: grouping, sort: sort, filterIsActive: filter.isActive)
        }
    }

    @ViewBuilder
    private var banners: some View {
        let problems = accountStore.accounts.compactMap { account in
            inbox.accountErrors[account.id].map { (account, $0) }
        }
        if !problems.isEmpty || inbox.lastError != nil {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(problems, id: \.0.id) { account, message in
                    Label {
                        Text(verbatim: "\(account.login): \(message)")
                    } icon: {
                        ServiceIcon(kind: account.kind, size: 12)
                    }
                }
                if let lastError = inbox.lastError {
                    HStack(alignment: .top) {
                        Text(verbatim: lastError)
                        Spacer()
                        Button("Dismiss") { inbox.lastError = nil }
                            .buttonStyle(.borderless)
                    }
                }
            }
            .font(.caption)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .systemYellow).opacity(0.15))
            Divider()
        }
    }
}

/// The grouped list of items.
private struct InboxListView: View {
    let sections: [InboxSection]
    let accounts: [Account.ID: Account]
    let grouping: InboxGrouping
    let sort: InboxSort
    let filterIsActive: Bool

    @Environment(InboxStore.self) private var inbox

    var body: some View {
        // Re-render every minute so relative times like "5 minutes ago" stay current.
        TimelineView(.everyMinute) { _ in
            // A ScrollView rather than a List: a plain List pins the top section's header with a
            // divider under it, so it looked unlike the others. The scroll bar appears as set in
            // System Settings > Appearance.
            ScrollView {
                // Lazy, so rows are only built as they scroll into view.
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        if let header = section.header {
                            VStack(spacing: 4) {
                                SectionHeaderView(header: header, showsMarkAllRead: grouping.supportsMarkAllRead) {
                                    Task { await inbox.markAllRead(in: section, grouping: grouping, filterIsActive: filterIsActive) }
                                }
                                .padding(.horizontal, 6)
                                Divider()
                            }
                            // Space above every header separates it from the group before.
                            .padding(.top, 12)
                            .padding(.bottom, 2)
                        }

                        ForEach(section.items) { item in
                            InboxRow(
                                item: item,
                                account: accounts[item.accountID],
                                showsAccount: grouping != .account,
                                sort: sort
                            ) {
                                Task { await inbox.markRead(item) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                .animation(.default, value: sections)
            }
        }
    }
}

#Preview("Empty") {
    let accounts = AccountStore(settings: PreviewSettingsStore(), credentials: PreviewCredentialStore())
    let inbox = InboxStore(accounts: accounts)
    MenuBarContentView()
        .environment(accounts)
        .environment(inbox)
        .environment(PollEngine.preview(inbox: inbox))
        .environment(LaunchAtLogin())
}

#Preview("Many items") {
    let accounts = AccountStore(settings: PreviewSettingsStore(), credentials: PreviewCredentialStore())
    let account = Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "heaths", userID: "1")
    // More items than fit, to show scrolling and every group header.
    let items = (0..<15).map { index in
        let repo = ["cli/cli", "rust-lang/rust", "Azure/azure-sdk-for-rust"][index % 3]
        return InboxItem(
            accountID: account.id, serviceID: "\(index)", repositoryHost: "github.com", repositoryFullName: repo,
            number: 1000 + index, title: "Sample item \(index + 1)", kind: index.isMultiple(of: 2) ? .issue : .pullRequest,
            state: .open, reason: ItemReason(label: "subscribed", rawValue: "subscribed"), avatarURLs: [],
            updatedAt: .now.addingTimeInterval(Double(-index) * 3600), createdAt: nil,
            webURL: URL(string: "https://github.com/\(repo)")!, unread: true
        )
    }
    InboxListView(
        sections: sections(for: items, accounts: [account.id: account]),
        accounts: [account.id: account],
        grouping: .repository,
        sort: .updatedDescending,
        filterIsActive: false
    )
    .environment(InboxStore(accounts: accounts))
    .frame(width: 480, height: 500)
}

// MARK: - Preview support

/// In-memory stores so previews never touch iCloud or the Keychain.
private nonisolated final class PreviewSettingsStore: SyncedSettingsStore, @unchecked Sendable {
    private var values: [String: Data] = [:]
    func data(forKey key: String) -> Data? { values[key] }
    func set(_ data: Data?, forKey key: String) { values[key] = data }
    var changes: AsyncStream<Void> { AsyncStream { _ in } }
}

private nonisolated struct PreviewCredentialStore: CredentialStore {
    func token(for accountID: UUID) throws -> String? { nil }
    func setToken(_ token: String, for accountID: UUID) throws {}
    func removeToken(for accountID: UUID) throws {}
}
