import Foundation
import Testing
@testable import ForgeInbox

@MainActor
struct AddGitLabAccountModelTests {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())

    @Test(arguments: [
        ("gitlab.example.com", "https://gitlab.example.com/api/v4"),
        ("https://gitlab.example.com/", "https://gitlab.example.com/api/v4"),
        ("https://example.com/gitlab/", "https://example.com/gitlab/api/v4"),
        ("https://gitlab.example.com/api/v4", "https://gitlab.example.com/api/v4"),
        ("http://localhost:8080", "http://localhost:8080/api/v4"),
    ])
    func parsesServer(text: String, expected: String) {
        #expect(AddGitLabAccountModel.apiURL(from: text)?.absoluteString == expected)
    }

    @Test(arguments: ["", "   ", "ftp://gitlab.example.com"])
    func rejectsInvalidServer(text: String) {
        #expect(AddGitLabAccountModel.apiURL(from: text) == nil)
    }

    @Test func needsTokenAndServer() {
        let model = AddGitLabAccountModel(accounts: accounts, clientID: "")
        #expect(!model.canSubmit)

        model.personalAccessToken = "glpat-x"
        #expect(model.canSubmit)

        model.host = .selfManaged
        #expect(!model.canSubmit)

        model.server = "gitlab.example.com"
        #expect(model.canSubmit)
    }

    @Test func tokenLinkPrefillsNameAndScope() throws {
        let model = AddGitLabAccountModel(accounts: accounts)
        model.host = .selfManaged
        model.server = "https://example.com/gitlab"

        let url = try #require(model.newTokenURL)

        #expect(url.absoluteString == "https://example.com/gitlab/-/user_settings/personal_access_tokens?name=Forge%20Inbox&scopes=api")
    }

    @Test func submitSavesAccountForTokenOwner() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.absoluteString == "https://gitlab.com/api/v4/user")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer glpat-x")
            return (.stub(request), Data(#"{"id": 42, "username": "heaths", "name": "Heath"}"#.utf8))
        }
        let model = AddGitLabAccountModel(accounts: accounts, clientID: "", session: session)
        model.personalAccessToken = " glpat-x\n"

        model.submit()
        await model.waitForSubmission()

        guard case .finished(let account) = model.phase else {
            Issue.record("Expected finished, got \(model.phase); error: \(model.errorMessage ?? "none")")
            return
        }
        #expect(account.kind == .gitlab)
        #expect(account.login == "heaths")
        #expect(account.userID == "42")
        #expect(account.baseURL.absoluteString == "https://gitlab.com/api/v4")
        #expect(accounts.accounts.map(\.id) == [account.id])
    }

    @Test func submitShowsErrorForBadToken() async {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, status: 401), Data(#"{"message":"401 Unauthorized"}"#.utf8))
        }
        let model = AddGitLabAccountModel(accounts: accounts, clientID: "", session: session)
        model.personalAccessToken = "bad"

        model.submit()
        await model.waitForSubmission()

        #expect(model.phase == .editing)
        #expect(model.errorMessage != nil)
        #expect(accounts.accounts.isEmpty)
    }

    @Test func selfManagedBrowserSignInNeedsApplicationID() {
        let model = AddGitLabAccountModel(accounts: accounts, clientID: "builtin")
        #expect(model.method == .browser)
        #expect(model.oauthClientID == "builtin")

        model.host = .selfManaged
        model.server = "gitlab.example.com"
        #expect(model.method == .personalAccessToken)

        model.method = .browser
        #expect(!model.canSubmit)

        model.customClientID = " mine "
        #expect(model.oauthClientID == "mine")
        #expect(model.canSubmit)
    }

    @Test func browserSignInSavesRefreshableTokenAndClientID() async throws {
        let credentials = InMemoryCredentialStore()
        let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: credentials)
        let session = StubURLProtocol.makeSession { request in
            switch request.url?.path {
            case "/oauth/authorize_device":
                // A zero interval keeps the test from waiting between polls.
                return (.stub(request), Data(#"{"device_code":"dc","user_code":"U","verification_uri":"https://gitlab.example.com/oauth/device","expires_in":300,"interval":0}"#.utf8))
            case "/oauth/token":
                return (.stub(request), Data(#"{"access_token":"a","token_type":"Bearer","expires_in":7200,"refresh_token":"r","scope":"api","created_at":1}"#.utf8))
            case "/api/v4/user":
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer a")
                return (.stub(request), Data(#"{"id": 42, "username": "heaths", "name": "Heath"}"#.utf8))
            default:
                return (.stub(request, status: 404), Data())
            }
        }
        let model = AddGitLabAccountModel(accounts: accounts, clientID: "", session: session)
        model.host = .selfManaged
        model.server = "gitlab.example.com"
        model.method = .browser
        model.customClientID = "mine"

        model.submit()
        await model.waitForSubmission()

        guard case .finished(let account) = model.phase else {
            Issue.record("Expected finished, got \(model.phase); error: \(model.errorMessage ?? "none")")
            return
        }
        #expect(account.oauthClientID == "mine")
        let stored = try #require(try credentials.token(for: account.id))
        let token = StoredToken(storageString: stored)
        #expect(token.accessToken == "a")
        #expect(token.refreshToken == "r")
        #expect(token.expiresAt != nil)
    }
}
