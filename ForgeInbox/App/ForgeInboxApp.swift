import SwiftUI

/// The app entry point: a menu bar extra with no Dock icon (`LSUIElement`).
@main
struct ForgeInboxApp: App {
    @State private var launchAtLogin = LaunchAtLogin()

    var body: some Scene {
        // MenuBarIcon is a template image, so macOS tints it for light, dark and highlighted menu bars.
        MenuBarExtra("Forge Inbox", image: "MenuBarIcon") {
            MenuBarContentView()
                .environment(launchAtLogin)
        }
        // The default menu style can only show plain menu items, not rich rows.
        .menuBarExtraStyle(.window)
    }
}
