import Foundation
import GitHubKit

extension AccessToken {
    /// The token as stored in the Keychain: JSON, so the expiry and refresh token travel with it.
    nonisolated var storageString: String {
        guard let data = try? JSONEncoder().encode(self) else { return value }
        return String(decoding: data, as: UTF8.self)
    }

    /// Reads a stored token. Plain text that isn't JSON, such as a token saved before
    /// refresh support, is treated as a token that doesn't expire.
    nonisolated init(storageString: String) {
        if let token = try? JSONDecoder().decode(AccessToken.self, from: Data(storageString.utf8)) {
            self = token
        } else {
            self.init(storageString)
        }
    }
}
