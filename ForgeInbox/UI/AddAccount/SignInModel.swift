import Foundation
import GitHubKit
import GitLabKit

/// What the sign-in sheet needs from a forge's account model, so one sheet serves every forge.
protocol SignInModel: AnyObject, Observable {
    /// The account being signed in to again, if any.
    var existing: Account? { get }
    /// Whether sign-in uses the browser rather than a personal access token.
    var usesBrowser: Bool { get }
    var personalAccessToken: String { get set }
    /// Where to create a personal access token with the right scopes filled in.
    var newTokenURL: URL? { get }
    var canSubmit: Bool { get }
    var errorMessage: String? { get }
    /// Whether nothing is in progress, so the user can edit and submit.
    var isEditing: Bool { get }
    /// Whether a request is in flight, such as fetching a code or checking the token.
    var isWorking: Bool { get }
    /// The code to enter while waiting for the user to authorize in the browser.
    var pendingCode: PendingDeviceCode? { get }
    /// The authorization page open in the browser while waiting for its redirect, for flows
    /// without a code to enter.
    var pendingBrowserURL: URL? { get }
    /// Whether the system opened the browser and will bring the user back, with nothing to reopen.
    var isWaitingForBrowser: Bool { get }
    /// The saved account once sign-in finishes.
    var finishedAccount: Account? { get }
    func submit()
    func cancel()
}

/// A device-flow code the user enters on the forge.
struct PendingDeviceCode: Equatable {
    let userCode: String
    /// Where to enter it, with the code filled in when the forge supports that.
    let verificationURL: URL
}

/// Signing in again produced a token for a different user than the account's.
nonisolated struct AccountMismatchError: LocalizedError {
    /// The account's user.
    let expected: String
    /// The user the token belongs to.
    let actual: String
    /// Whether the user pasted a personal access token rather than signing in with the browser.
    let isPersonalAccessToken: Bool

    var errorDescription: String? {
        isPersonalAccessToken
            ? String(localized: "This token belongs to \(actual), but this account is \(expected).",
                     comment: "The arguments are usernames, e.g. \"This token belongs to octocat, but this account is heaths.\"")
            : String(localized: "You signed in as \(actual), but this account is \(expected).",
                     comment: "The arguments are usernames, e.g. \"You signed in as octocat, but this account is heaths.\"")
    }
}

extension SignInModel {
    var pendingBrowserURL: URL? { nil }
    var isWaitingForBrowser: Bool { false }
}

extension AddGitHubAccountModel: SignInModel {
    var usesBrowser: Bool { method == .browser }
    var isEditing: Bool { phase == .editing }
    var isWorking: Bool { phase == .requestingCode || phase == .verifying }

    var pendingCode: PendingDeviceCode? {
        guard case .waitingForAuthorization(let code) = phase else { return nil }
        return PendingDeviceCode(userCode: code.userCode, verificationURL: code.verificationURL)
    }

    var finishedAccount: Account? {
        guard case .finished(let account) = phase else { return nil }
        return account
    }
}

extension AddGitLabAccountModel: SignInModel {
    var usesBrowser: Bool { method == .browser }
    var isEditing: Bool { phase == .editing }
    var isWorking: Bool { phase == .requestingCode || phase == .verifying }

    var pendingCode: PendingDeviceCode? {
        guard case .waitingForAuthorization(let code) = phase else { return nil }
        return PendingDeviceCode(userCode: code.userCode, verificationURL: code.verificationURLComplete ?? code.verificationURL)
    }

    var finishedAccount: Account? {
        guard case .finished(let account) = phase else { return nil }
        return account
    }
}

extension AddGiteaAccountModel: SignInModel {
    var usesBrowser: Bool { method == .browser }
    var isEditing: Bool { phase == .editing }
    var isWorking: Bool { phase == .verifying }
    // Gitea and Forgejo have no device codes; the user only approves in the browser.
    var pendingCode: PendingDeviceCode? { nil }

    var personalAccessToken: String {
        get { accessToken }
        set { accessToken = newValue }
    }

    var pendingBrowserURL: URL? {
        guard case .waitingForBrowser(let url) = phase else { return nil }
        return url
    }

    var finishedAccount: Account? {
        guard case .finished(let account) = phase else { return nil }
        return account
    }
}

extension AddTangledAccountModel: SignInModel {
    var usesBrowser: Bool { method == .browser }
    var isEditing: Bool { phase == .editing }
    var isWorking: Bool { phase == .verifying }
    var isWaitingForBrowser: Bool { phase == .waitingForBrowser }
    var pendingCode: PendingDeviceCode? { nil }
    // Where app passwords are created depends on the account's server.
    var newTokenURL: URL? { nil }

    var personalAccessToken: String {
        get { appPassword }
        set { appPassword = newValue }
    }

    var finishedAccount: Account? {
        guard case .finished(let account) = phase else { return nil }
        return account
    }
}
