import AppKit
import os
import SwiftUI

/// How inbox rows show their details, which depends on the list's grouping and sort.
///
/// Set with `.environment(\.inboxRowOptions, ...)` on the list, not passed to each row: rows a
/// lazy stack has already built don't get new parameters while their item is unchanged, but they
/// do see environment changes.
struct InboxRowOptions: Equatable {
    /// Whether to show the service's icon, which is redundant when the group header shows it.
    var showsServiceIcon = true
    /// Whether to show the account login, which is redundant when grouped by account.
    var showsAccount = true
    /// The list's sort, which picks the date the row shows.
    var sort: InboxSort = .updatedDescending
}

extension EnvironmentValues {
    /// Display options for every ``InboxRow`` in this view.
    @Entry var inboxRowOptions = InboxRowOptions()
}

/// One inbox item: repository line, title and details, with avatars at the trailing edge.
///
/// The whole row opens the item. While hovered, the avatars give way to a Mark as Read button,
/// or Mark as Done for services with to-dos.
struct InboxRow: View {
    let item: InboxItem
    let account: Account?
    /// Called once the browser accepts the item's URL.
    let onOpen: () -> Void
    let onMarkRead: () -> Void

    @Environment(\.inboxRowOptions) private var options
    @Environment(\.openURL) private var openURL
    @State private var isHovering = false

    private var capabilities: AdapterCapabilities { account?.kind.capabilities ?? [] }

    var body: some View {
        // The button sits beside the link in a ZStack, not inside its label, so clicking
        // it marks the item read instead of opening it.
        ZStack(alignment: .trailing) {
            Button(action: open) {
                content
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isLink)
            .accessibilityElement(children: .combine)

            if isHovering {
                Button(action: onMarkRead) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.borderless)
                .hoverHighlight()
                .help(capabilities.markReadTitle)
                .accessibilityLabel(capabilities.markReadTitle)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .hoverHighlightBackground(isHovering)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Open", action: open)
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.webURL.absoluteString, forType: .string)
            }
            Divider()
            Button(capabilities.markReadTitle, action: onMarkRead)
        }
        // Hover isn't available to VoiceOver or the keyboard, so offer the action here too.
        .accessibilityAction(named: capabilities.markReadTitle, onMarkRead)
    }

    /// Opens the item in the default browser and reports it once the browser accepts it.
    private func open() {
        // The browser can't report when the page loads, so accepting the URL is as far as we can see.
        openURL(item.webURL) { accepted in
            Logger.UI.read.info("Open item \(item.serviceID, privacy: .private(mask: .hash)) for account \(item.accountID, privacy: .public): \(accepted ? "accepted" : "refused", privacy: .public)")
            if accepted { onOpen() }
        }
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 8) {
            StateIconView(kind: item.kind, state: item.state)

            VStack(alignment: .leading, spacing: 2) {
                repositoryLine
                // verbatim: titles with backticks or asterisks show as typed, not as Markdown.
                Text(verbatim: item.title)
                    .font(.body)
                    .lineLimit(2)
                detailsLine
            }

            Spacer(minLength: 8)
        }
        // Reserve room for two overlapping avatars so long titles don't run under them.
        .padding(.trailing, 40)
        // An overlay centers the avatars vertically without stretching the row's height.
        .overlay(alignment: .trailing) {
            avatars
                // Hidden rather than removed, so nothing shifts when the button appears.
                .opacity(isHovering ? 0 : 1)
        }
    }

    private var repositoryLine: some View {
        HStack(spacing: 4) {
            Text(verbatim: item.number.map { "\(item.repositoryFullName) #\($0)" } ?? item.repositoryFullName)
            if let account {
                if options.showsServiceIcon && account.kind.allowsLogo {
                    ServiceIcon(kind: account.kind, size: 11)
                        .padding(.leading, 2)
                } else {
                    // The same separator as the details line; the stack's spacing stands in for its spaces.
                    Text(verbatim: "·")
                }
                Text(account.kind.displayName)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private var detailsLine: some View {
        // Join only the parts that exist, so there are no stray separators.
        let parts = [options.showsAccount ? account?.login : nil, item.reason?.label].compactMap { $0 }
        let prefix = parts.isEmpty ? "" : parts.joined(separator: " · ") + " · "
        // Redraw just this line every minute so "5 minutes ago" stays current, not the whole list.
        return TimelineView(.everyMinute) { _ in
            (Text(verbatim: prefix) + dateText)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    /// The date the list is sorted by, labeled. Items without a created date show when they were modified.
    private var dateText: Text {
        if options.sort == .createdDescending, let createdAt = item.createdAt {
            return Text("created \(createdAt, format: .relative(presentation: .named))",
                        comment: "Inbox row: when the item was created, e.g. \"created 3 days ago\".")
        }
        return Text("modified \(item.updatedAt, format: .relative(presentation: .named))",
                    comment: "Inbox row: when the item was last modified, e.g. \"modified 5 minutes ago\".")
    }

    private var avatars: some View {
        // Negative spacing overlaps the avatars.
        HStack(spacing: -6) {
            ForEach(Array(item.avatarURLs.prefix(2)), id: \.self) { url in
                AvatarView(url: url)
            }
        }
    }
}

#Preview("Service icon") {
    ForgeInbox.preview(showsServiceIcon: true)
}

#Preview("Without service icon") {
    ForgeInbox.preview(showsServiceIcon: false)
}

// MARK: - Preview support

/// A couple InboxRows with the service icon visible or not.
@MainActor
private func preview(showsServiceIcon: Bool) -> some View {
    let account = Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "heaths", userID: "1")
    let items = [
        InboxItem(accountID: account.id, serviceID: "1", repositoryHost: "github.com", repositoryFullName: "rust-lang/cargo",
                  number: 13290, title: "Tracking Issue for `update --precise` with pre-release", kind: .issue, state: .open,
                  reason: ItemReason(label: "commented", rawValue: "comment"),
                  avatarURLs: [URL(string: "https://avatars.githubusercontent.com/u/1?v=4")!, URL(string: "https://avatars.githubusercontent.com/u/2?v=4")!], updatedAt: .now.addingTimeInterval(-72_000),
                  createdAt: nil, webURL: URL(string: "https://github.com/rust-lang/cargo/issues/13290")!, unread: true),
        InboxItem(accountID: account.id, serviceID: "2", repositoryHost: "github.com", repositoryFullName: "Azure/azure-sdk-for-rust",
                  number: 2222, title: "Add device code credential", kind: .pullRequest, state: .merged,
                  reason: ItemReason(label: "review requested", rawValue: "review_requested"), avatarURLs: [], updatedAt: .now.addingTimeInterval(-600),
                  createdAt: nil, webURL: URL(string: "https://github.com/Azure/azure-sdk-for-rust/pull/2222")!, unread: true),
    ]
    return VStack(spacing: 0) {
        ForEach(items) { item in
            InboxRow(item: item, account: account, onOpen: {}, onMarkRead: {})
        }
    }
    .frame(width: 480)
    .padding(.vertical)
    .environment(\.inboxRowOptions, InboxRowOptions(showsServiceIcon: showsServiceIcon))
}
