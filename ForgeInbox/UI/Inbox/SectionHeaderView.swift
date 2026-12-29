import SwiftUI

/// A group header, with Mark All Read (or Mark All Done) for repository and account groups.
struct SectionHeaderView: View {
    let header: InboxSectionHeader
    let showsMarkAllRead: Bool
    /// Whether to keep the service icon slot. Drop it when no visible header has a logo,
    /// so there's no empty gutter.
    var showsServiceIconSlot = true
    let onMarkAllRead: () -> Void

    /// What the group's service supports, or none for groups that mix services.
    private var capabilities: AdapterCapabilities {
        switch header {
        case .repository(_, let service): service?.capabilities ?? []
        case .account(let account): account.kind.capabilities
        case .type: []
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            label
            Spacer()
            if showsMarkAllRead {
                Button(action: onMarkAllRead) {
                    Image(systemName: "checklist.checked")
                }
                .buttonStyle(.borderless)
                .hoverHighlight()
                .help(capabilities.markAllReadTitle)
                .accessibilityLabel(capabilities.markAllReadTitle)
            }
        }
        // The system's style for section titles.
        .font(.headline)
    }

    @ViewBuilder
    private var label: some View {
        switch header {
        case .repository(let fullName, let service):
            if let service, showsServiceIconSlot { ServiceIcon(kind: service, size: 13) }
            Text(verbatim: fullName)
        case .account(let account):
            if showsServiceIconSlot { ServiceIcon(kind: account.kind, size: 13) }
            Text(account.kind.displayName)
            Text(verbatim: account.login)
                .foregroundStyle(.secondary)
        case .type(let kind):
            StateIconView(kind: kind, state: .unknown, size: 13)
            Text(kind.pluralTitle)
        }
    }
}
