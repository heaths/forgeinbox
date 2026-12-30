import AppIntents
import SwiftUI

/// The app entry point: a menu bar extra with no Dock icon (`LSUIElement`), plus the
/// Add Account and Settings windows.
@main
struct ForgeInboxApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var launchAtLogin = LaunchAtLogin()
    @State private var accountStore: AccountStore
    @State private var inbox: InboxStore
    @State private var pollEngine: PollEngine

    init() {
        // Previews and tests run inside the app process, so they get in-memory services that
        // never touch iCloud, the Keychain or Spotlight, and an engine that never polls.
        if Self.isRunningForPreviews || Self.isHostingTests {
            let accountStore = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
            _accountStore = State(initialValue: accountStore)
            let inbox = InboxStore(accounts: accountStore)
            _inbox = State(initialValue: inbox)
            _pollEngine = State(initialValue: .preview(inbox: inbox))
            return
        }

        // Wire the real services here; tests pass in-memory ones instead.
        let accountStore = AccountStore(settings: CloudSettingsStore(), credentials: KeychainCredentialStore(),
                                        deviceCredentials: KeychainCredentialStore.thisDevice())
        _accountStore = State(initialValue: accountStore)
        let spotlight = SpotlightIndexer(index: CoreSpotlightIndex(), fileURL: SpotlightIndexer.defaultFileURL)
        let inbox = InboxStore(accounts: accountStore, spotlight: spotlight)
        _inbox = State(initialValue: inbox)
        let pollEngine = PollEngine(
            inbox: inbox,
            scheduler: BackgroundActivityPollScheduler(),
            conditions: MacPollConditionsProvider(),
        )
        _pollEngine = State(initialValue: pollEngine)

        // App Intents such as RefreshInboxIntent get these through @Dependency.
        AppDependencyManager.shared.add(dependency: pollEngine)
        AppDependencyManager.shared.add(dependency: inbox)
        AppDependencyManager.shared.add(dependency: spotlight)
        appDelegate.onOpenItem = { id in
            guard let entry = spotlight.entries(for: [id]).first else { return }
            Task { await inbox.openFromSpotlight(id: id, webURL: entry.webURL) }
        }
    }

    /// Whether Xcode is hosting this process to render previews.
    private static let isRunningForPreviews = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"

    /// Whether this process is the host app for unit tests.
    private static let isHostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        // Previews run inside the app process; keep their status item out of the menu bar.
        MenuBarExtra(isInserted: .constant(!Self.isRunningForPreviews)) {
            MenuBarContentView()
                .environment(launchAtLogin)
                .environment(accountStore)
                .environment(inbox)
                .environment(pollEngine)
        } label: {
            MenuBarLabel(hasNewItems: inbox.hasNewItems)
                // The label appears at launch, so polling starts before the menu is first opened.
                .task { await pollEngine.start() }
                .statusItemMenu()
                .environment(launchAtLogin)
        }
        // The default menu style can only show plain menu items, not rich rows.
        .menuBarExtraStyle(.window)

        Window("Add Account", id: WindowID.addAccount) {
            AddAccountView(accountStore: accountStore)
                .bringToFront()
                .environment(accountStore)
                .environment(inbox)
                .environment(pollEngine)
        }
        // Follows the form's height, which depends on the service and sign-in method.
        .windowResizability(.contentSize)
        // Only open when asked, not at launch.
        .defaultLaunchBehavior(.suppressed)

        // Opened from the menu bar banner, whose panel closes when the user goes to the browser.
        WindowGroup("Sign In", id: WindowID.signIn, for: Account.ID.self) { $accountID in
            SignInWindow(accountID: accountID)
                .bringToFront()
                .environment(accountStore)
                .environment(inbox)
                .environment(pollEngine)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        // An open sign-in isn't worth restoring after a relaunch.
        .restorationBehavior(.disabled)

        Settings {
            SettingsView()
                .bringToFront()
                .environment(launchAtLogin)
                .environment(accountStore)
                .environment(inbox)
                .environment(pollEngine)
        }
    }
}
