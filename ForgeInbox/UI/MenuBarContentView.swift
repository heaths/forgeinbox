import SwiftUI

/// The window shown from the menu bar icon.
struct MenuBarContentView: View {
    @Environment(LaunchAtLogin.self) private var launchAtLogin

    var body: some View {
        VStack(spacing: 0) {
            // Placeholder until the inbox list and add-account flow exist.
            ContentUnavailableView(
                "No Accounts",
                systemImage: "tray",
                description: Text("Add a GitHub account to see your notifications here.")
            )
            .frame(maxHeight: .infinity)

            Divider()
            toolbar
        }
        .frame(width: 480, height: 360)
    }

    private var toolbar: some View {
        // @Bindable turns the environment object into something $-bindings can come from.
        @Bindable var launchAtLogin = launchAtLogin

        return HStack {
            Spacer()
            Menu {
                Toggle("Launch at Login", isOn: $launchAtLogin.isEnabled)
                Divider()
                Button("Quit Forge Inbox") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More")
        }
        .padding(8)
    }
}

#Preview {
    MenuBarContentView()
        .environment(LaunchAtLogin())
}
