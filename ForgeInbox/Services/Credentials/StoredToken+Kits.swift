import Foundation
import GiteaKit
import GitHubKit
import GitLabKit

extension StoredToken {
    /// Keeps a GitHub token's value, refresh token and expiry for the Keychain.
    nonisolated init(_ token: GitHubKit.AccessToken) {
        self.init(accessToken: token.value, refreshToken: token.refreshToken, expiresAt: token.expiresAt)
    }

    /// Keeps a GitLab token's value, refresh token and expiry for the Keychain.
    nonisolated init(_ token: GitLabKit.AccessToken) {
        self.init(accessToken: token.value, refreshToken: token.refreshToken, expiresAt: token.expiresAt)
    }

    /// Keeps a Gitea, Forgejo or Codeberg token's value, refresh token and expiry for the Keychain.
    nonisolated init(_ token: GiteaKit.AccessToken) {
        self.init(accessToken: token.value, refreshToken: token.refreshToken, expiresAt: token.expiresAt)
    }
}
