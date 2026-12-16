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
            systemImageName: "arrow.clockwise"
        )
    }
}
