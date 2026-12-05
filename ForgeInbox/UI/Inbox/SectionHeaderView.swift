import SwiftUI

/// A group header, with Mark All Read for repository and account groups.
struct SectionHeaderView: View {
    let header: InboxSectionHeader
    let showsMarkAllRead: Bool
    let onMarkAllRead: () -> Void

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
                .help("Mark All Read")
                .accessibilityLabel("Mark All Read")
            }
        }
        // The system's style for section titles.
        .font(.headline)
    }

    @ViewBuilder
    private var label: some View {
        switch header {
        case .repository(let fullName, let service):
            if let service { ServiceIcon(kind: service, size: 13) }
            Text(verbatim: fullName)
        case .account(let account):
            ServiceIcon(kind: account.kind, size: 13)
            Text(account.kind.displayName)
            Text(verbatim: account.login)
                .foregroundStyle(.secondary)
        case .type(let kind):
            StateIconView(kind: kind, state: .unknown, size: 13)
            Text(kind.pluralTitle)
        }
    }
}
