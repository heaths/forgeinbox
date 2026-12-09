import Foundation

/// Stores account tokens.
nonisolated protocol CredentialStore: Sendable {
    /// Returns the account's token, or `nil` if none is stored (yet).
    func token(for accountID: UUID) throws -> String?

    /// Stores or replaces the account's token.
    func setToken(_ token: String, for accountID: UUID) throws

    /// Removes the account's token. Succeeds if there was none.
    func removeToken(for accountID: UUID) throws
}

/// Errors about missing credentials.
nonisolated enum CredentialError: LocalizedError, SignInRequiring {
    /// The account exists but its token hasn't arrived, for example while iCloud Keychain syncs.
    case missingToken

    var errorDescription: String? {
        switch self {
        case .missingToken:
            String(localized: "Waiting for iCloud Keychain to sync this account's token. If this persists, sign in again.")
        }
    }

    // Signing in again saves a token, which fixes it if the token never syncs.
    var requiresSignIn: Bool { true }
}
