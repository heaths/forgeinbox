import Foundation
import Testing
@testable import ForgeInbox

/// Stands in for the iCloud key-value store.
final class FakeCloud: CloudKeyValueStore {
    var values: [String: Data] = [:]
    var synchronizeCount = 0

    func data(forKey key: String) -> Data? { values[key] }
    func set(_ data: Data?, forKey key: String) { values[key] = data }
    func synchronize() -> Bool {
        synchronizeCount += 1
        return true
    }
}

@MainActor
struct CloudSettingsStoreTests {
    let cloud = FakeCloud()
    let local = UserDefaults(suiteName: UUID().uuidString)!
    let notificationCenter = NotificationCenter()
    let key = "accounts"
    let localData = Data("local".utf8)
    let cloudData = Data("cloud".utf8)

    func makeStore(cloud: FakeCloud?) -> CloudSettingsStore {
        CloudSettingsStore(cloud: cloud, local: local, notificationCenter: notificationCenter)
    }

    func postChange(reason: Int, keys: [String]) {
        notificationCenter.post(
            name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: cloud,
            userInfo: [NSUbiquitousKeyValueStoreChangeReasonKey: reason, NSUbiquitousKeyValueStoreChangedKeysKey: keys]
        )
    }

    @Test func withoutICloudUsesLocalCopy() async {
        let store = makeStore(cloud: nil)
        store.set(localData, forKey: key)

        #expect(store.data(forKey: key) == localData)
        #expect(local.data(forKey: key) == localData)
        var changes = store.changes.makeAsyncIterator()
        #expect(await changes.next() == nil)
    }

    @Test func synchronizesWhenCreated() {
        _ = makeStore(cloud: cloud)
        #expect(cloud.synchronizeCount == 1)
    }

    @Test func seedsEmptyICloudWithLocalCopy() {
        local.set(localData, forKey: key)
        let store = makeStore(cloud: cloud)

        #expect(store.data(forKey: key) == localData)
        #expect(cloud.values[key] == localData)
    }

    @Test func prefersICloudAndRefreshesLocalCopy() {
        local.set(localData, forKey: key)
        cloud.values[key] = cloudData
        let store = makeStore(cloud: cloud)

        #expect(store.data(forKey: key) == cloudData)
        #expect(local.data(forKey: key) == cloudData)
    }

    @Test func setWritesBoth() {
        let store = makeStore(cloud: cloud)
        store.set(localData, forKey: key)

        #expect(cloud.values[key] == localData)
        #expect(local.data(forKey: key) == localData)
    }

    @Test(arguments: [
        (NSUbiquitousKeyValueStoreServerChange, SyncedSettingsChange.server),
        (NSUbiquitousKeyValueStoreInitialSyncChange, .initialSync),
        (NSUbiquitousKeyValueStoreAccountChange, .accountChange),
    ])
    func externalChangeMirrorsKeysAndYieldsReason(reason: Int, expected: SyncedSettingsChange) async {
        let store = makeStore(cloud: cloud)
        var changes = store.changes.makeAsyncIterator()

        cloud.values[key] = cloudData
        postChange(reason: reason, keys: [key])

        #expect(await changes.next() == expected)
        #expect(local.data(forKey: key) == cloudData)
    }

    @Test func quotaViolationIsNotAChange() async {
        let store = makeStore(cloud: cloud)
        var changes = store.changes.makeAsyncIterator()

        postChange(reason: NSUbiquitousKeyValueStoreQuotaViolationChange, keys: [])
        postChange(reason: NSUbiquitousKeyValueStoreServerChange, keys: [])

        #expect(await changes.next() == .server)
    }
}
