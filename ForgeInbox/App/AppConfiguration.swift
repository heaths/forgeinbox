import Foundation

/// App-wide constants.
enum AppConfiguration {
    /// The client ID of the GitHub OAuth app used for browser sign-in and token refresh,
    /// or empty to offer only personal access tokens.
    ///
    /// The OAuth app is registered on github.com with "Enable Device Flow" checked. Client
    /// IDs aren't secret, so it's fine to commit.
    static let gitHubClientID: String = "Ov23ctxkEEBcYAOgI15X"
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
}
