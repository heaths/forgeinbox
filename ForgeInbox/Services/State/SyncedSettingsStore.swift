import Foundation
import os
import Security

/// Small values that sync across the user's Macs.
nonisolated protocol SyncedSettingsStore: Sendable {
    /// Returns the value for a key.
    func data(forKey key: String) -> Data?

    /// Stores a value, or removes it when `data` is `nil`.
    ///
    /// Prefer storing an empty value to removing one: a Mac that missed the removal could
    /// otherwise put its older copy back.
    func set(_ data: Data?, forKey key: String)

    /// Yields when iCloud changed values; it has one consumer.
    var changes: AsyncStream<SyncedSettingsChange> { get }
}

/// Why iCloud changed synced settings.
nonisolated enum SyncedSettingsChange: Sendable, Equatable {
    /// Another Mac changed them.
    case server

    /// This Mac downloaded iCloud's values for the first time, discarding any it wrote before.
    case initialSync

    /// The user signed in to a different iCloud account.
    case accountChange
}

/// The parts of `NSUbiquitousKeyValueStore` that ``CloudSettingsStore`` uses, so tests can fake iCloud.
nonisolated protocol CloudKeyValueStore: AnyObject {
    /// Returns the value for a key.
    func data(forKey key: String) -> Data?

    /// Stores a value, or removes it when `data` is `nil`.
    func set(_ data: Data?, forKey key: String)

    /// Exchanges changed values with iCloud.
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: CloudKeyValueStore {}

/// Syncs through the iCloud key-value store, with a local copy in `UserDefaults`.
///
/// The local copy keeps settings working when iCloud is off or the app lacks the
/// iCloud key-value storage entitlement, and seeds iCloud the first time it's used.
nonisolated final class CloudSettingsStore: SyncedSettingsStore, @unchecked Sendable {
    // UserDefaults and NSUbiquitousKeyValueStore are thread-safe, and `observer` is only
    // written in init, which is what makes @unchecked Sendable sound here.
    /// The iCloud store, or `nil` when the app isn't entitled to one.
    private let cloud: (any CloudKeyValueStore)?
    private let local: UserDefaults
    private let notificationCenter: NotificationCenter
    private let continuation: AsyncStream<SyncedSettingsChange>.Continuation
    private var observer: (any NSObjectProtocol)?

    let changes: AsyncStream<SyncedSettingsChange>

    /// Uses the app's iCloud store when the app is entitled to one.
    convenience init(local: UserDefaults = .standard) {
        // Touching the iCloud store without its entitlement logs a fault, so check first.
        let cloud = Self.hasKeyValueStoreEntitlement ? NSUbiquitousKeyValueStore.default : nil
        self.init(cloud: cloud, local: local, notificationCenter: .default)
    }

    /// Uses `cloud` for iCloud and listens for its changes on `notificationCenter`.
    init(cloud: (any CloudKeyValueStore)?, local: UserDefaults, notificationCenter: NotificationCenter) {
        self.cloud = cloud
        self.local = local
        self.notificationCenter = notificationCenter
        (changes, continuation) = AsyncStream.makeStream(of: SyncedSettingsChange.self)

        guard let cloud else {
            // Without iCloud nothing changes elsewhere, so the stream never yields.
            continuation.finish()
            return
        }
        // Observe before synchronizing so the initial download's notification isn't missed.
        observer = notificationCenter.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: cloud,
            queue: nil
        ) { [weak self] notification in
            self?.handleExternalChange(notification)
        }
        // Starts downloading values changed on other Macs since the last launch.
        cloud.synchronize()
    }

    deinit {
        if let observer {
            notificationCenter.removeObserver(observer)
        }
        continuation.finish()
    }

    func data(forKey key: String) -> Data? {
        let localData = local.data(forKey: key)
        guard let cloud else { return localData }
        guard let cloudData = cloud.data(forKey: key) else {
            // iCloud has nothing yet, as on the first launch with iCloud: seed it with this Mac's copy.
            // If iCloud did have a value it hadn't downloaded, it discards this write and
            // posts an initial sync change instead.
            if let localData {
                cloud.set(localData, forKey: key)
            }
            return localData
        }
        // Keep the local copy current in case iCloud is turned off later.
        if cloudData != localData {
            local.set(cloudData, forKey: key)
        }
        return cloudData
    }

    func set(_ data: Data?, forKey key: String) {
        cloud?.set(data, forKey: key)
        local.set(data, forKey: key)
    }

    private func handleExternalChange(_ notification: Notification) {
        let change: SyncedSettingsChange
        switch notification.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int {
        case NSUbiquitousKeyValueStoreInitialSyncChange:
            change = .initialSync
        case NSUbiquitousKeyValueStoreAccountChange:
            change = .accountChange
        case NSUbiquitousKeyValueStoreQuotaViolationChange:
            // Values still save locally; nothing else to do until they shrink.
            Logger.Storage.sync.error("iCloud key-value storage is over its quota")
            return
        default:
            change = .server
        }
        Logger.Storage.sync.info("iCloud settings changed: \(String(describing: change), privacy: .public)")

        // Mirror changed keys locally so they survive iCloud being turned off.
        let keys = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
        for key in keys {
            local.set(cloud?.data(forKey: key), forKey: key)
        }
        continuation.yield(change)
    }

    /// Whether this build is signed with the iCloud key-value storage entitlement.
    private static var hasKeyValueStoreEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.developer.ubiquity-kvstore-identifier" as CFString, nil) != nil
    }
}
