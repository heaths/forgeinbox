import Foundation
import Security

/// Small values that sync across the user's Macs.
nonisolated protocol SyncedSettingsStore: Sendable {
    /// Returns the value for a key.
    func data(forKey key: String) -> Data?

    /// Stores a value, or removes it when `data` is `nil`.
    func set(_ data: Data?, forKey key: String)

    /// Yields when another Mac changed a value.
    var changes: AsyncStream<Void> { get }
}

/// Syncs through the iCloud key-value store, with a local copy in `UserDefaults`.
///
/// The local copy keeps settings working when iCloud is off or the app lacks the
/// iCloud key-value storage entitlement.
nonisolated final class CloudSettingsStore: SyncedSettingsStore, @unchecked Sendable {
    // Both stores are thread-safe, which is what makes @unchecked Sendable sound here.
    /// The iCloud store, or `nil` when the app isn't entitled to one.
    private let cloud: NSUbiquitousKeyValueStore?
    private let local: UserDefaults

    init(local: UserDefaults = .standard) {
        self.local = local
        // Touching the iCloud store without its entitlement logs a fault, so check first.
        cloud = Self.hasKeyValueStoreEntitlement ? NSUbiquitousKeyValueStore.default : nil
        // Starts downloading values changed on other Macs since the last launch.
        cloud?.synchronize()
    }

    func data(forKey key: String) -> Data? {
        cloud?.data(forKey: key) ?? local.data(forKey: key)
    }

    func set(_ data: Data?, forKey key: String) {
        cloud?.set(data, forKey: key)
        local.set(data, forKey: key)
    }

    /// Whether this build is signed with the iCloud key-value storage entitlement.
    private static var hasKeyValueStoreEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.developer.ubiquity-kvstore-identifier" as CFString, nil) != nil
    }

    var changes: AsyncStream<Void> {
        // Without iCloud nothing changes elsewhere, so the stream never yields.
        guard cloud != nil else { return AsyncStream { _ in } }
        return AsyncStream { continuation in
            // Capture self (Sendable by assertion) rather than the non-Sendable stores directly.
            let task = Task { [self] in
                // No object filter: an app has only the default store, and passing it here
                // would send a non-Sendable value across tasks.
                let notifications = NotificationCenter.default.notifications(
                    named: NSUbiquitousKeyValueStore.didChangeExternallyNotification
                )
                for await notification in notifications {
                    // Mirror changed keys locally so they survive iCloud being turned off.
                    let keys = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
                    for key in keys {
                        local.set(cloud?.data(forKey: key), forKey: key)
                    }
                    continuation.yield()
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
