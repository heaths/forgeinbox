import AppKit
import os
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

    // The tallest the window grows before the list scrolls; updated each time the window opens.
    @State private var maxHeight = Self.maxHeightForCurrentScreen()

    // Keeps the last grouped sections, since the window redraws for many other reasons.
    @State private var sectionsCache = SectionsCache()

    var body: some View {
        VStack(spacing: 0) {
            banners
            ZStack {
                // An invisible copy sets the shortest height, so the window doesn't shrink and
                // jump around when the content is only a progress spinner or a short list.
                noAccounts.hidden()
                content
            }
            Divider()
            InboxToolbar(grouping: $grouping, sort: $sort, filter: $filter)
        }
        .frame(width: 480)
        .frame(maxHeight: maxHeight)
        // The window takes the content's natural height (up to the max) instead of a fixed one.
        .fixedSize(horizontal: false, vertical: true)
        .task {
            Logger.UI.polling.info("Inbox opened")
            await pollEngine.poll(.inboxOpened)
        }
        .onChange(of: appearsActive, initial: true) {
            inbox.isListVisible = appearsActive
            if appearsActive {
                maxHeight = Self.maxHeightForCurrentScreen()
            }
        }
        // Accounts can change in Settings or on another Mac.
        .onChange(of: accountStore.accounts) {
            Task { await pollEngine.poll(.accountsChanged) }
        }
    }

    @ViewBuilder
    private var content: some View {
        let (grouped, accounts) = sectionsCache.grouped(
            items: inbox.items, accounts: accountStore.accounts, grouping: grouping, sort: sort, filter: filter
        )

        if accountStore.accounts.isEmpty {
            noAccounts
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

    private var noAccounts: some View {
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
    }

    /// 80% of the visible height of the screen the mouse is on (where the menu bar icon was clicked), up to 560.
    private static func maxHeightForCurrentScreen() -> CGFloat {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        return min((screen?.visibleFrame.height ?? 700) * 0.8, 560)
    }

    @ViewBuilder
    private var banners: some View {
        let problems = accountStore.accounts.compactMap { account in
            inbox.accountErrors[account.id].map { (account, $0) }
        }
        let failure = inbox.lastError
        let failedLogin = failure.flatMap { failure in accountStore.accounts.first { $0.id == failure.accountID }?.login }
        let messages = problems.map { "\($0.login): \($1.message)" } + [failure.map { Self.bannerText(login: failedLogin, message: $0.message) }].compactMap { $0 }

        Group {
            if !messages.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(problems, id: \.0.id) { account, problem in
                        HStack(alignment: .firstTextBaseline) {
                            BannerLine(text: "\(account.login): \(problem.message)")
                            if problem.requiresSignIn {
                                Spacer()
                                // Bordered, like Dismiss: borderless text is easy to miss on the banner.
                                Button(account.signInActionTitle) { signIn(to: account) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                    }
                    if let failure {
                        HStack(alignment: .firstTextBaseline) {
                            BannerLine(text: Self.bannerText(login: failedLogin, message: failure.message))
                            Spacer()
                            Button("Dismiss") { inbox.lastError = nil }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
                .font(.caption)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .systemOrange).opacity(0.25))
                Divider()
            }
        }
        // The banner appears without focus moving to it, so VoiceOver wouldn't otherwise mention it.
        .onChange(of: messages) { old, new in
            for message in new where !old.contains(message) {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }

    /// Opens a window to sign in to `account` again; this panel closes when the user switches to the browser.
    private func signIn(to account: Account) {
        dismiss()
        NSApplication.shared.activate()
        openWindow(id: WindowID.signIn, value: account.id)
    }

    /// "login: message", or just the message if the account is gone.
    private static func bannerText(login: String?, message: String) -> String {
        login.map { "\($0): \(message)" } ?? message
    }
}

/// One problem in the banner, led by a warning symbol so it reads as an error at a glance.
private struct BannerLine: View {
    let text: String

    var body: some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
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

    /// Whether any visible header shows a service logo. If none does, headers drop the icon slot.
    private var headersShowLogo: Bool {
        sections.contains { section in
            switch section.header {
            case .repository(_, let service?): service.allowsLogo
            case .account(let account): account.kind.allowsLogo
            default: false
            }
        }
    }

    var body: some View {
        // A ScrollView rather than a List: a plain List pins the top section's header with a
        // divider under it, so it looked unlike the others. The scroll bar appears as set in
        // System Settings > Appearance.
        ScrollView {
            // Lazy, so rows are only built as they scroll into view.
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(sections) { section in
                    if let header = section.header {
                        VStack(spacing: 4) {
                            SectionHeaderView(header: header, showsMarkAllRead: grouping.supportsMarkAllRead,
                                              showsServiceIconSlot: headersShowLogo) {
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
                            account: accounts[item.accountID]
                        ) {
                            Task { await inbox.markRead(item) }
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            .animation(.default, value: sections)
            .environment(\.inboxRowOptions, InboxRowOptions(
                showsServiceIcon: !grouping.headerShowsService,
                showsAccount: grouping != .account,
                sort: sort
            ))
        }
    }
}

/// Remembers the last grouped sections and returns them again while the inputs are unchanged.
///
/// A class kept in `@State`, so updating it while drawing doesn't trigger another redraw.
private final class SectionsCache {
    private struct Inputs: Equatable {
        let items: [InboxItem]
        let accounts: [Account]
        let grouping: InboxGrouping
        let sort: InboxSort
        let filter: InboxFilter
    }

    private var inputs: Inputs?
    private var cached: (sections: [InboxSection], accounts: [Account.ID: Account]) = ([], [:])

    /// The grouped sections and accounts by ID, computed again only when an input changed.
    ///
    /// Comparing is cheap while nothing changed: arrays that share storage are equal without
    /// comparing elements, and the store keeps the same arrays until they change.
    func grouped(
        items: [InboxItem], accounts: [Account], grouping: InboxGrouping, sort: InboxSort, filter: InboxFilter
    ) -> (sections: [InboxSection], accounts: [Account.ID: Account]) {
        let current = Inputs(items: items, accounts: accounts, grouping: grouping, sort: sort, filter: filter)
        if current != inputs {
            let byID = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
            cached = (sections(for: items, accounts: byID, grouping: grouping, sort: sort, filter: filter), byID)
            inputs = current
        }
        return cached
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

#Preview("A few items") {
    previewWithItems(count: 4)
}

#Preview("Many items") {
    // More items than fit, to show scrolling and every group header.
    previewWithItems(count: 15)
}

#Preview("Errors") {
    previewWithItems(
        count: 2,
        accountErrors: ["The server is unavailable (503).", "Bad credentials."],
        markReadError: "Couldn't mark as read: The request timed out."
    )
}

#Preview("Sign-in problems") {
    // One OAuth account and one personal access token account, plus a temporary problem.
    previewWithItems(
        count: 2,
        accountErrors: ["GitHub no longer accepts this sign-in. Sign in again.", "The GitHub token is invalid or was revoked.", "The server is unavailable (503)."],
        signInErrors: [0, 1],
        oauthAccounts: [0]
    )
}

// MARK: - Preview support

/// The whole menu bar window with `count` sample items, sized as in the app.
///
/// - Parameters:
///   - accountErrors: Banner errors in order, one account each: the first belongs to the account
///     with the items, the rest to extra accounts ("heaths-2", …). Their refreshes fail with them.
///   - markReadError: If set, shown last in the banner as a failed mark-read.
///   - signInErrors: Indexes into `accountErrors` that need the user to sign in again.
///   - oauthAccounts: Indexes of accounts signed in with OAuth rather than a personal access token.
@MainActor
private func previewWithItems(count: Int, accountErrors: [String] = [], markReadError: String? = nil,
                              signInErrors: Set<Int> = [], oauthAccounts: Set<Int> = []) -> some View {
    let accounts = AccountStore(settings: PreviewSettingsStore(), credentials: PreviewCredentialStore())
    let added = (0..<max(accountErrors.count, 1)).map { index in
        try! accounts.add(
            Account(kind: .github, baseURL: URL(string: "https://api.github.com")!,
                    login: index == 0 ? "heaths" : "heaths-\(index + 1)", userID: "\(index + 1)",
                    oauthClientID: oauthAccounts.contains(index) ? "app" : nil),
            token: ""
        )
    }
    let items = (0..<count).map { index in
        let repo = ["cli/cli", "rust-lang/rust", "Azure/azure-sdk-for-rust"][index % 3]
        return InboxItem(
            accountID: added[index % added.count].id, serviceID: "\(index)", repositoryHost: "github.com", repositoryFullName: repo,
            number: 1000 + index, title: "Sample item \(index + 1)", kind: index.isMultiple(of: 2) ? .issue : .pullRequest,
            state: .open, reason: ItemReason(label: "subscribed", rawValue: "subscribed"), avatarURLs: [],
            updatedAt: .now.addingTimeInterval(Double(-index) * 3600), createdAt: nil,
            webURL: URL(string: "https://github.com/\(repo)")!, unread: true
        )
    }
    let fetchErrors = Dictionary(uniqueKeysWithValues: zip(added.map(\.id), accountErrors))
    let inbox = InboxStore.preview(accounts: accounts, items: items, fetchErrors: fetchErrors,
                                   signInErrors: Set(signInErrors.map { added[$0].id }))
    if let account = added.first {
        inbox.lastError = markReadError.map { MarkReadFailure(accountID: account.id, message: $0) }
    }
    return MenuBarContentView()
        .environment(accounts)
        .environment(inbox)
        .environment(PollEngine.preview(inbox: inbox))
        .environment(LaunchAtLogin())
}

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
