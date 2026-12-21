import Foundation
import os

/// Settings kept only in memory, so tests and previews never touch iCloud or `UserDefaults`.
nonisolated final class InMemorySettingsStore: SyncedSettingsStore {
    private let values = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])

    func data(forKey key: String) -> Data? {
        values.withLock { $0[key] }
    }

    func set(_ data: Data?, forKey key: String) {
        values.withLock { $0[key] = data }
    }

    var changes: AsyncStream<SyncedSettingsChange> { AsyncStream { _ in } }
}
