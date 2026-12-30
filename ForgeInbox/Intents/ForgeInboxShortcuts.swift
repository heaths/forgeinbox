import AppIntents

/// The App Shortcuts that Spotlight, Siri and Shortcuts offer without any setup.
nonisolated struct ForgeInboxShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RefreshInboxIntent(),
            phrases: [
                "Refresh \(.applicationName)",
                "Check \(.applicationName)",
            ],
            shortTitle: "Refresh",
            systemImageName: "arrow.clockwise",
        )
        AppShortcut(
            intent: OpenInboxItemIntent(),
            phrases: [
                "Open an item in \(.applicationName)",
            ],
            shortTitle: "Open Inbox Item",
            systemImageName: "tray",
        )
    }
}
