import Foundation
import os

/// Tokens kept only in memory, so tests and previews never touch the Keychain.
nonisolated final class InMemoryCredentialStore: CredentialStore {
    private let state = OSAllocatedUnfairLock(initialState: State())

    private struct State {
        var tokens: [UUID: String] = [:]
        var failsToSave = false
    }

    /// Whether ``setToken(_:for:)`` throws, to simulate a Keychain failure.
    var failsToSave: Bool {
        get { state.withLock { $0.failsToSave } }
        set { state.withLock { $0.failsToSave = newValue } }
    }

    func token(for accountID: UUID) throws -> String? {
        state.withLock { $0.tokens[accountID] }
    }

    func setToken(_ token: String, for accountID: UUID) throws {
        try state.withLock {
            if $0.failsToSave { throw KeychainError(status: errSecInteractionNotAllowed) }
            $0.tokens[accountID] = token
        }
    }

    func removeToken(for accountID: UUID) throws {
        state.withLock { $0.tokens[accountID] = nil }
    }
}
