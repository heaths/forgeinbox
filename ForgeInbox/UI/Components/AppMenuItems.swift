import AppKit
import SwiftUI

/// The app's menu items: Settings, Launch at Login and Quit.
///
/// Shared by the toolbar's More menu and the menu bar icon's right-click menu.
struct AppMenuItems: View {
    /// Opens the Settings window; each caller closes or activates what it needs to first.
    let openSettings: () -> Void

    @Environment(LaunchAtLogin.self) private var launchAtLogin

    var body: some View {
        // @Bindable turns the environment object into something $-bindings can come from.
        @Bindable var launchAtLogin = launchAtLogin

        Button("Settings…", action: openSettings)
            .keyboardShortcut(",")
        Toggle("Launch at Login", isOn: $launchAtLogin.isEnabled)
        Divider()
        Button("Quit Forge Inbox") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
