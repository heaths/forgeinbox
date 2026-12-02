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
}
