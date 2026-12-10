import AppKit
import os
import SwiftUI

/// The icon buttons along the bottom of the inbox window.
struct InboxToolbar: View {
    @Binding var grouping: InboxGrouping
    @Binding var sort: InboxSort
    @Binding var filter: InboxFilter

    @Environment(InboxStore.self) private var inbox
    @Environment(PollEngine.self) private var pollEngine
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    // Closes the menu bar window, which is transient like a menu.
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // The hover highlight pads each control, so tighter spacing keeps the icons where they were.
        HStack(spacing: 4) {
            Menu {
                // An inline picker inside a menu shows a checkmark on the current choice.
                Picker("Group By", selection: $grouping) {
                    ForEach(InboxGrouping.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "rectangle.3.group")
            }
            .toolbarMenu(help: "Group by")

            Menu {
                Picker("Sort By", selection: $sort) {
                    ForEach(InboxSort.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .toolbarMenu(help: "Sort by")

            Menu {
                // A Picker needs one selected value, but each kind toggles on its own. A titled
                // Section gives the same menu heading as the inline pickers above.
                Section("Filter") {
                    ForEach(ItemKind.allCases, id: \.self) { kind in
                        Toggle(kind.pluralTitle, isOn: binding(for: kind))
                    }
                }
            } label: {
                Image(systemName: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
            }
            .toolbarMenu(help: "Filter")

            Spacer()

            Button {
                Logger.UI.polling.info("Refresh requested")
                Task { await pollEngine.poll(.user) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .toolbarButton(help: "Refresh")
            .disabled(inbox.isRefreshing)

            Button {
                openAddAccount()
            } label: {
                Image(systemName: "plus")
            }
            .toolbarButton(help: "Add Account")

            Menu {
                AppMenuItems {
                    // Close the menu bar window first, as other menu bar apps do. A menu bar app
                    // isn't frontmost, so bring it forward with its window.
                    dismiss()
                    NSApplication.shared.activate()
                    openSettings()
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .toolbarMenu(help: "More")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func openAddAccount() {
        dismiss()
        NSApplication.shared.activate()
        openWindow(id: WindowID.addAccount)
    }

    /// A binding that adds or removes one kind from the filter.
    private func binding(for kind: ItemKind) -> Binding<Bool> {
        Binding {
            filter.kinds.contains(kind)
        } set: { isOn in
            if isOn { filter.kinds.insert(kind) } else { filter.kinds.remove(kind) }
        }
    }
}

private extension View {
    /// Styles an icon-only toolbar menu and gives it a tooltip and accessibility label.
    func toolbarMenu(help: LocalizedStringKey) -> some View {
        menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .hoverHighlight()
            .help(help)
            .accessibilityLabel(help)
    }

    /// Styles an icon-only toolbar button and gives it a tooltip and accessibility label.
    func toolbarButton(help: LocalizedStringKey) -> some View {
        buttonStyle(.borderless)
            .hoverHighlight()
            .help(help)
            .accessibilityLabel(help)
    }
}
