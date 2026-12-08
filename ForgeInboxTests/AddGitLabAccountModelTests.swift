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
        let model = AddGitLabAccountModel(accounts: accounts)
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
        let model = AddGitLabAccountModel(accounts: accounts, session: session)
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
        let model = AddGitLabAccountModel(accounts: accounts, session: session)
        model.personalAccessToken = "bad"

        model.submit()
        await model.waitForSubmission()

        #expect(model.phase == .editing)
        #expect(model.errorMessage != nil)
        #expect(accounts.accounts.isEmpty)
    }
}
