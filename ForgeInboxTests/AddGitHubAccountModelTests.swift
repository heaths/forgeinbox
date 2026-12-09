import Foundation
import Testing
@testable import ForgeInbox

@MainActor
struct AddGitHubAccountModelTests {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())

    @Test func dotcomDefaultsToBrowserWithClientID() {
        let model = AddGitHubAccountModel(accounts: accounts, clientID: "client")

        #expect(model.isBrowserSignInAvailable)
        #expect(model.method == .browser)
        #expect(model.canSubmit)
    }

    @Test func dotcomUsesTokenWithoutClientID() {
        let model = AddGitHubAccountModel(accounts: accounts, clientID: "")

        #expect(!model.isBrowserSignInAvailable)
        #expect(model.method == .personalAccessToken)
    }

    @Test func enterpriseOffersOnlyToken() {
        let model = AddGitHubAccountModel(accounts: accounts, clientID: "client")

        model.host = .enterprise

        #expect(!model.isBrowserSignInAvailable)
        #expect(model.method == .personalAccessToken)
    }

    @Test func enterpriseNeverSubmitsBrowserSignIn() {
        let model = AddGitHubAccountModel(accounts: accounts, clientID: "client")
        model.host = .enterprise
        model.enterpriseHost = "ghe.example.com"

        // Even if something sets the method back, browser sign-in can't start.
        model.method = .browser
        #expect(!model.canSubmit)

        model.method = .personalAccessToken
        #expect(!model.canSubmit)
        model.personalAccessToken = "ghp_token"
        #expect(model.canSubmit)
    }

    @Test func switchingBackToDotcomRestoresBrowser() {
        let model = AddGitHubAccountModel(accounts: accounts, clientID: "client")

        model.host = .enterprise
        model.host = .dotcom

        #expect(model.isBrowserSignInAvailable)
        #expect(model.method == .browser)
    }

    @Test func enterpriseBrowserSignInWithCustomClientID() {
        let model = AddGitHubAccountModel(accounts: accounts, clientID: "client")
        model.host = .enterprise
        model.enterpriseHost = "ghe.example.com"
        model.method = .browser

        model.customClientID = "ghe-app"

        #expect(model.isBrowserSignInAvailable)
        #expect(model.oauthClientID == "ghe-app")
        #expect(model.canSubmit)
    }

    @Test func customClientIDOverridesBuiltInOnDotcom() {
        let model = AddGitHubAccountModel(accounts: accounts, clientID: "client")

        model.customClientID = "mine"

        #expect(model.oauthClientID == "mine")
    }

    // MARK: - Signing in again

    private func addExisting(oauthClientID: String? = nil) throws -> Account {
        try accounts.add(Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "heaths",
                                 userID: "1", oauthClientID: oauthClientID), token: "old")
    }

    private func userSession(id: Int, login: String) -> URLSession {
        StubURLProtocol.makeSession { request in
            (.stub(request), Data(#"{"id": \#(id), "login": "\#(login)"}"#.utf8))
        }
    }

    @Test func reauthenticatingTokenAccountReplacesTokenAndKeepsID() async throws {
        let existing = try addExisting()
        let model = AddGitHubAccountModel(reauthenticating: existing, accounts: accounts, session: userSession(id: 1, login: "heaths"))
        #expect(model.method == .personalAccessToken)
        #expect(model.apiBaseURL == existing.baseURL)

        model.personalAccessToken = "new"
        model.submit()
        await model.waitForSubmission()

        #expect(model.finishedAccount?.id == existing.id)
        #expect(accounts.accounts.count == 1)
        #expect(try accounts.credentials.token(for: existing.id) == "new")
    }

    @Test func reauthenticatingRejectsADifferentUser() async throws {
        let existing = try addExisting()
        let model = AddGitHubAccountModel(reauthenticating: existing, accounts: accounts, session: userSession(id: 2, login: "octocat"))

        model.personalAccessToken = "theirs"
        model.submit()
        await model.waitForSubmission()

        #expect(model.phase == .editing)
        #expect(model.errorMessage?.contains("octocat") == true)
        #expect(accounts.accounts.map(\.login) == ["heaths"])
        #expect(try accounts.credentials.token(for: existing.id) == "old")
    }

    @Test func reauthenticatingOAuthAccountUsesItsApp() throws {
        let existing = try addExisting(oauthClientID: "their-app")
        let model = AddGitHubAccountModel(reauthenticating: existing, accounts: accounts)

        #expect(model.method == .browser)
        #expect(model.oauthClientID == "their-app")
        #expect(model.canSubmit)
    }
}
