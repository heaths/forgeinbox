import AppIntents
import os

/// Refreshes every account right away, like the Refresh button in the inbox.
///
/// Like that button, it skips the wait between scheduled polls but still honors a forge's
/// `Retry-After` or rate-limit reset.
struct RefreshInboxIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Inbox"
    static let description = IntentDescription("Checks every account for new notifications and to-dos.")

    /// The engine the app registers with ``AppDependencyManager`` at launch.
    @Dependency private var pollEngine: PollEngine

    func perform() async throws -> some IntentResult {
        Logger.UI.polling.info("Refresh requested by intent")
        await pollEngine.poll(.user)
        return .result()
    }
}
