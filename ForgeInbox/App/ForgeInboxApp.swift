import SwiftUI

/// The app entry point: a menu bar extra with no Dock icon (`LSUIElement`), plus the
/// Add Account and Settings windows.
@main
struct ForgeInboxApp: App {
    @State private var launchAtLogin = LaunchAtLogin()
    @State private var accountStore: AccountStore
    @State private var inbox: InboxStore

    init() {
        // Wire the real services here; tests and previews pass in-memory ones instead.
        let accountStore = AccountStore(settings: CloudSettingsStore(), credentials: KeychainCredentialStore())
        _accountStore = State(initialValue: accountStore)
        _inbox = State(initialValue: InboxStore(accounts: accountStore))
    }

    var body: some Scene {
        // MenuBarIcon is a template image, so macOS tints it for light, dark and highlighted menu bars.
        MenuBarExtra("Forge Inbox", image: "MenuBarIcon") {
            MenuBarContentView()
                .environment(launchAtLogin)
                .environment(accountStore)
                .environment(inbox)
        }
        // The default menu style can only show plain menu items, not rich rows.
        .menuBarExtraStyle(.window)

        Window("Add Account", id: WindowID.addAccount) {
            AddAccountView(accountStore: accountStore)
                .environment(accountStore)
                .environment(inbox)
        }
        // Open at a size that shows the whole form; the content's minimum keeps it from shrinking smaller.
        .defaultSize(width: 460, height: 420)
        .windowResizability(.contentMinSize)
        // Only open when asked, not at launch.
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView()
                .environment(launchAtLogin)
                .environment(accountStore)
                .environment(inbox)
        }
    }
}
