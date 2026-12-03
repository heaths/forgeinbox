import AppKit
import SwiftUI

/// The icon buttons along the bottom of the inbox window.
struct InboxToolbar: View {
    @Binding var grouping: InboxGrouping
    @Binding var sort: InboxSort
    @Binding var filter: InboxFilter

    @Environment(InboxStore.self) private var inbox
    @Environment(PollEngine.self) private var pollEngine
    @Environment(LaunchAtLogin.self) private var launchAtLogin
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    // Closes the menu bar window, which is transient like a menu.
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // @Bindable turns the environment object into something $-bindings can come from.
        @Bindable var launchAtLogin = launchAtLogin

        HStack(spacing: 12) {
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
                Task { await pollEngine.poll(.user) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(inbox.isRefreshing)
            .help("Refresh")
            .accessibilityLabel("Refresh")

            Button {
                openAddAccount()
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .help("Add Account")
            .accessibilityLabel("Add Account")

            Menu {
                Button("Settings…") {
                    // Close the menu bar window first, as other menu bar apps do. A menu bar app
                    // isn't frontmost, so bring it forward with its window.
                    dismiss()
                    NSApplication.shared.activate()
                    openSettings()
                }
                .keyboardShortcut(",")
                Toggle("Launch at Login", isOn: $launchAtLogin.isEnabled)
                Divider()
                Button("Quit Forge Inbox") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .toolbarMenu(help: "More")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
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
            .help(help)
            .accessibilityLabel(help)
    }
}
