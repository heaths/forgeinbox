import AppKit
import CoreSpotlight

/// Handles events SwiftUI only delivers to windows, which a menu bar app may not have open.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Opens the inbox item with this ID, chosen in Spotlight.
    var onOpenItem: ((InboxItem.ID) -> Void)?

    /// Spotlight normally runs ``OpenInboxItemIntent``, but sends this when it doesn't know the
    /// action, such as when another copy of the app without it is installed.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
              let id = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              let onOpenItem else { return false }
        onOpenItem(id)
        return true
    }
}
