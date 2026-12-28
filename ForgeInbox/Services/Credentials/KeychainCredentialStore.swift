import Foundation
import Security

/// Stores tokens in the Keychain, synced through iCloud Keychain when the app is entitled to.
///
/// Synced items need the data protection keychain, which needs the Keychain Sharing
/// capability. Without it, tokens are stored in the local login keychain instead.
/// ``thisDevice(service:)`` makes a store whose items never sync.
nonisolated struct KeychainCredentialStore: CredentialStore {
    /// The Keychain service name items are stored under.
    let service: String

    /// Whether items sync to the user's other devices.
    let isSynced: Bool

    /// Creates a store that syncs.
    init(service: String = defaultService) {
        self.init(service: service, isSynced: true)
    }

    private init(service: String, isSynced: Bool) {
        self.service = service
        self.isSynced = isSynced
    }

    /// Creates a store for secrets that only work on this device.
    ///
    /// Its items have their own service name, so an account can't confuse one with a synced token.
    static func thisDevice(service: String = defaultService) -> KeychainCredentialStore {
        KeychainCredentialStore(service: service + ".device", isSynced: false)
    }

    private static let defaultService = Bundle.main.bundleIdentifier ?? "dev.heaths.ForgeInbox"

    func token(for accountID: UUID) throws -> String? {
        var query = matchQuery(for: accountID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        // Look in the synced (data protection) keychain first, then the local fallback.
        for useDataProtection in [true, false] {
            var result: CFTypeRef?
            let status = SecItemCopyMatching(Self.query(query, dataProtection: useDataProtection) as CFDictionary, &result)
            switch status {
            case errSecSuccess:
                guard let data = result as? Data else { throw KeychainError(status: errSecDecode) }
                return String(decoding: data, as: UTF8.self)
            case errSecItemNotFound, errSecMissingEntitlement:
                continue
            default:
                throw KeychainError(status: status)
            }
        }
        return nil
    }

    func setToken(_ token: String, for accountID: UUID) throws {
        try removeToken(for: accountID)

        var attributes = baseQuery(for: accountID)
        attributes[kSecValueData as String] = Data(token.utf8)
        attributes[kSecAttrLabel as String] = "Forge Inbox account token"
        // Polling runs in the background, so the token must be readable whenever the Mac
        // has been unlocked once. "ThisDeviceOnly" classes can't sync.
        attributes[kSecAttrAccessible as String] = isSynced ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        var protected = Self.query(attributes, dataProtection: true)
        protected[kSecAttrSynchronizable as String] = isSynced
        var status = SecItemAdd(protected as CFDictionary, nil)

        if status == errSecMissingEntitlement {
            status = SecItemAdd(Self.query(attributes, dataProtection: false) as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func removeToken(for accountID: UUID) throws {
        for useDataProtection in [true, false] {
            let status = SecItemDelete(Self.query(matchQuery(for: accountID), dataProtection: useDataProtection) as CFDictionary)
            guard [errSecSuccess, errSecItemNotFound, errSecMissingEntitlement].contains(status) else {
                throw KeychainError(status: status)
            }
        }
    }

    // MARK: - Queries

    private func baseQuery(for accountID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString,
        ]
    }

    /// A query that matches the item whether or not it syncs.
    private func matchQuery(for accountID: UUID) -> [String: Any] {
        var query = baseQuery(for: accountID)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        return query
    }

    private static func query(_ query: [String: Any], dataProtection: Bool) -> [String: Any] {
        var query = query
        if dataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }
}

/// A Keychain Services failure.
nonisolated struct KeychainError: LocalizedError {
    let status: OSStatus

    var errorDescription: String? {
        (SecCopyErrorMessageString(status, nil) as String?) ?? String(localized: "Keychain error \(Int(status)).", comment: "The argument is a numeric OSStatus code.")
    }
}
