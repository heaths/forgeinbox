import Foundation
import os
import Testing
@testable import ForgeInbox

@MainActor
struct AddGiteaAccountModelTests {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())

    @Test(arguments: [
        ("git.example.com", "https://git.example.com/api/v1"),
        ("https://example.com/git/", "https://example.com/git/api/v1"),
        ("https://git.example.com/api/v1", "https://git.example.com/api/v1"),
        ("http://localhost:3000", "http://localhost:3000/api/v1"),
    ])
    func parsesServer(text: String, expected: String) {
        #expect(AddGiteaAccountModel.apiURL(from: text)?.absoluteString == expected)
    }

    @Test func hostDependsOnService() {
        let model = AddGiteaAccountModel(accounts: accounts, clientIDs: [:])
        #expect(model.apiBaseURL?.absoluteString == "https://gitea.com/api/v1")

        model.service = .codeberg
        #expect(model.isHosted)
        #expect(model.apiBaseURL?.absoluteString == "https://codeberg.org/api/v1")

        // Forgejo has no hosted instance of its own; Codeberg is listed separately.
        model.service = .forgejo
        #expect(!model.isHosted)
        #expect(model.apiBaseURL == nil)
        model.server = "git.example.com"
        #expect(model.newTokenURL?.absoluteString == "https://git.example.com/user/settings/applications")
    }

    @Test func browserSignInNeedsAClientID() {
        let model = AddGiteaAccountModel(accounts: accounts, clientIDs: [.codeberg: "built-in"])
        #expect(model.method == .accessToken)
        #expect(!model.hasBuiltInClientID)

        model.service = .codeberg
        #expect(model.method == .browser)
        #expect(model.oauthClientID == "built-in")
        #expect(model.canSubmit)

        // The built-in app belongs to codeberg.org, not to other servers.
        model.service = .forgejo
        model.server = "git.example.com"
        model.method = .browser
        #expect(!model.canSubmit)
        model.customClientID = "mine"
        #expect(model.canSubmit)
    }

    @Test func tokenSignInDetectsForgejo() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
            return switch request.url?.path {
            case "/api/v1/user": (.stub(request), Data(#"{"id": 7, "login": "heaths"}"#.utf8))
            case "/api/forgejo/v1/version": (.stub(request), Data(#"{"version": "13.0.0"}"#.utf8))
            default: (.stub(request, status: 404), Data())
            }
        }
        // Picking Gitea for a Forgejo server still records Forgejo.
        let model = AddGiteaAccountModel(accounts: accounts, clientIDs: [:], session: session)
        model.host = .selfHosted
        model.server = "git.example.com"
        model.accessToken = " tok\n"

        model.submit()
        await model.waitForSubmission()

        guard case .finished(let account) = model.phase else {
            Issue.record("Expected finished, got \(model.phase); error: \(model.errorMessage ?? "none")")
            return
        }
        #expect(account.kind == .forgejo)
        #expect(account.login == "heaths")
        #expect(account.userID == "7")
        #expect(account.oauthClientID == nil)
        #expect(account.baseURL.absoluteString == "https://git.example.com/api/v1")
    }

    @Test func browserSignInExchangesTheRedirectedCode() async throws {
        let session = StubURLProtocol.makeSession { request in
            switch request.url?.path {
            case "/login/oauth/access_token":
                let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                #expect(body.contains("code=the-code"))
                #expect(body.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A50000%2F"))
                return (.stub(request), Data(#"{"access_token":"gto","expires_in":3600,"refresh_token":"rt"}"#.utf8))
            case "/api/v1/user":
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer gto")
                return (.stub(request), Data(#"{"id": 7, "login": "heaths"}"#.utf8))
            default:
                return (.stub(request, status: 404), Data())
            }
        }
        let receiver = FakeRedirectReceiver()
        var opened: [URL] = []
        let model = AddGiteaAccountModel(accounts: accounts, clientIDs: [.codeberg: "app"], session: session,
                                         makeReceiver: { receiver }) { url in
            opened.append(url)
            // The user approves: the browser comes back with the code and the same state.
            let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
            receiver.redirect = URL(string: "http://127.0.0.1:50000/?code=the-code&state=\(state)")
        }
        model.service = .codeberg

        model.submit()
        await model.waitForSubmission()

        guard case .finished(let account) = model.phase else {
            Issue.record("Expected finished, got \(model.phase); error: \(model.errorMessage ?? "none")")
            return
        }
        #expect(opened.first?.host() == "codeberg.org")
        #expect(account.kind == .codeberg)
        #expect(account.oauthClientID == "app")
        #expect(receiver.stopped)
        let stored = StoredToken(storageString: try #require(try accounts.credentials.token(for: account.id)))
        #expect(stored.refreshToken == "rt")
    }

    @Test func signingInAgainRejectsADifferentUser() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request), Data(#"{"id": 8, "login": "octocat"}"#.utf8))
        }
        let existing = try accounts.add(Account(kind: .gitea, baseURL: URL(string: "https://gitea.com/api/v1")!, login: "heaths", userID: "7"), token: "old")
        let model = AddGiteaAccountModel(reauthenticating: existing, accounts: accounts, session: session)
        model.accessToken = "new"

        model.submit()
        await model.waitForSubmission()

        #expect(model.phase == .editing)
        #expect(model.errorMessage?.contains("octocat") == true)
    }
}

/// Hands back a redirect the test sets, instead of listening on a port.
nonisolated final class FakeRedirectReceiver: AuthorizationRedirectReceiving {
    private struct State {
        var redirect: URL?
        var stopped = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var redirect: URL? {
        get { state.withLock { $0.redirect } }
        set { state.withLock { $0.redirect = newValue } }
    }

    var stopped: Bool { state.withLock { $0.stopped } }

    func start() async throws -> URL { URL(string: "http://127.0.0.1:50000/")! }

    func waitForRedirect() async throws -> URL {
        guard let redirect else { throw CancellationError() }
        return redirect
    }

    func stop() { state.withLock { $0.stopped = true } }
}
