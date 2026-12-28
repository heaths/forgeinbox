import Foundation

/// App-wide constants.
enum AppConfiguration {
    /// The client ID of the github.com OAuth app used for browser sign-in, or empty to offer
    /// only personal access tokens unless the user enters their own app's client ID.
    ///
    /// The OAuth app is registered on github.com with "Enable Device Flow" checked, and with
    /// token expiration enabled so tokens come with refresh tokens. Client IDs aren't secret,
    /// so it's fine to commit.
    static let gitHubClientID: String = "Ov23ctxkEEBcYAOgI15X"

    /// The application ID of the gitlab.com OAuth application used for browser sign-in, or
    /// empty to offer only personal access tokens unless the user enters their own.
    ///
    /// The application is non-confidential with the `api` scope; GitLab tokens always expire
    /// and come with refresh tokens.
    static let gitLabClientID: String = "2545ae11a5dda3fb9fe4ebcfd22a16c9cc129bdffab617781aa3c01858bc913f"

    /// The client ID of the gitea.com OAuth application used for browser sign-in, or empty to
    /// offer only access tokens unless the user enters their own.
    ///
    /// The application is registered on gitea.com as a public client (not confidential) with
    /// the redirect URI `http://127.0.0.1/`, which matches any port. Client IDs aren't secret.
    static let giteaComClientID: String = "e0950e18-1509-4e07-8362-4eec542cd7b3"

    /// The client ID of the codeberg.org OAuth application used for browser sign-in, or empty
    /// to offer only access tokens unless the user enters their own.
    ///
    /// The application is registered on codeberg.org the same way as ``giteaComClientID``. Forgejo doesn't implement OAuth scopes yet, so its tokens have full access.
    static let codebergClientID: String = "8f7b52d2-c8a4-4b5a-b47b-f0106638cb2d"

    /// The client ID of browser sign-in for Tangled: the address of the published
    /// `docs/oauth-client-metadata.json`. Changing it ends every session.
    static let tangledClientID: String = "https://forgeinbox.heaths.dev/oauth-client-metadata.json"

    /// Where the browser returns after Tangled sign-in. Its scheme must be the host of
    /// ``tangledClientID`` in reverse order, and the client metadata must list it.
    nonisolated static let tangledRedirectURI = URL(string: "dev.heaths.forgeinbox:/callback")!

    /// Where users report problems and ask for help.
    static let supportURL = URL(string: "https://github.com/heaths/forgeinbox/issues")!
}

extension AppConfiguration {
    /// A base poll interval that replaces the user's setting, or `nil` to use the setting.
    ///
    /// Debug builds check every minute so changes on a forge show up quickly while testing.
    static var baseIntervalOverride: Duration? {
        #if DEBUG
        IntervalPolicy.minimumBase
        #else
        nil
        #endif
    }
}

/// Identifiers for windows opened with `openWindow(id:)`.
enum WindowID {
    static let addAccount = "add-account"
    /// Signs in to one account again; its value is the account's ID.
    static let signIn = "sign-in"
}
