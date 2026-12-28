import Foundation
import TangledKit
import Testing
@testable import ForgeInbox

@MainActor
struct AddTangledAccountModelTests {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    let tangled = FakeTangled()

    func submit(handle: String, password: String) async -> AddTangledAccountModel {
        let model = AddTangledAccountModel(accounts: accounts, session: tangled.session)
        model.method = .appPassword
        model.handle = handle
        model.appPassword = password
        model.submit()
        await model.waitForSubmission()
        return model
    }

    @Test func addsAccount() async throws {
        let model = await submit(handle: " @Alice.tngl.sh ", password: "app-pass\n")

        guard case .finished(let account) = model.phase else {
            Issue.record("Expected finished, got \(model.phase); error: \(model.errorMessage ?? "none")")
            return
        }
        #expect(account.kind == .tangled)
        #expect(account.login == "alice.tngl.sh")
        #expect(account.userID == FakeTangled.did)
        #expect(account.webHost == "tangled.org")
        #expect(account.oauthClientID == nil)
        #expect(try accounts.credentials.token(for: account.id) == "app-pass")
        // The session used for checking is ended, and only the user's own server saw the password.
        #expect(tangled.count("deleteSession") == 1)
        #expect(tangled.current.passwordHosts == ["pds.example.com"])
    }

    @Test func needsBothFields() {
        let model = AddTangledAccountModel(accounts: accounts, session: tangled.session)
        model.method = .appPassword
        #expect(!model.canSubmit)
        model.handle = "alice.tngl.sh"
        #expect(!model.canSubmit)
        model.appPassword = "app-pass"
        #expect(model.canSubmit)
    }

    @Test(arguments: ["abcd-efgh-ijkl-mnop", "alice", "alice@example.com"])
    func sendsNothingForAnInvalidHandle(handle: String) async {
        let model = await submit(handle: handle, password: "app-pass")

        #expect(model.phase == .editing)
        #expect(model.errorMessage == "Enter your full handle, including the domain.")
        #expect(tangled.current.hosts.isEmpty)
    }

    @Test func refusesMainPassword() async {
        tangled.update { $0.scope = "com.atproto.access" }

        let model = await submit(handle: "alice.tngl.sh", password: "app-pass")

        #expect(model.errorMessage == "That's your main password. Use an app password instead.")
        #expect(accounts.accounts.isEmpty)
        #expect(tangled.count("deleteSession") == 1)
    }

    @Test(arguments: [
        ("nobody.tngl.sh", "app-pass", "No account found for that handle."),
        ("alice.tngl.sh", "wrong", "The app password is wrong or was revoked."),
    ])
    func explainsFailures(handle: String, password: String, message: String) async {
        let model = await submit(handle: handle, password: password)

        #expect(model.phase == .editing)
        #expect(model.errorMessage == message)
        #expect(accounts.accounts.isEmpty)
    }

    @Test func updatesAppPassword() async throws {
        let existing = try accounts.add(Account(kind: .tangled, baseURL: URL(string: "https://tangled.org")!, login: "old.example.com", userID: FakeTangled.did), token: "old")
        let model = AddTangledAccountModel(reauthenticating: existing, accounts: accounts, session: tangled.session)
        model.personalAccessToken = "app-pass"

        model.submit()
        await model.waitForSubmission()

        #expect(model.finishedAccount?.id == existing.id)
        // The handle changed since; the account is found by its DID.
        #expect(accounts.accounts.map(\.login) == ["alice.tngl.sh"])
        #expect(try accounts.credentials.token(for: existing.id) == "app-pass")
    }

    // MARK: - Browser

    /// The redirect after the user approves.
    func approve(_ url: URL, _ scheme: String) -> URL {
        URL(string: "\(scheme):/callback?code=the-code&iss=https%3A%2F%2Fauth.example.com&state=\(tangled.current.oauthState)")!
    }

    func signInWithBrowser(reauthenticating account: Account? = nil,
                           authenticate: @escaping @MainActor (URL, String) async throws -> URL) async -> AddTangledAccountModel {
        let model = AddTangledAccountModel(reauthenticating: account, accounts: accounts, session: tangled.session, authenticate: authenticate)
        if account == nil { model.handle = "alice.tngl.sh" }
        #expect(model.usesBrowser)
        model.submit()
        await model.waitForSubmission()
        return model
    }

    @Test func browserSignInKeepsTheSessionOnThisMac() async throws {
        var opened: [URL] = []
        let model = await signInWithBrowser { url, scheme in
            opened.append(url)
            #expect(scheme == "dev.heaths.forgeinbox")
            return approve(url, scheme)
        }

        let account = try #require(model.finishedAccount, "\(model.errorMessage ?? "none")")
        #expect(opened.map { $0.host() } == ["auth.example.com"])
        #expect(account.oauthClientID == "https://forgeinbox.heaths.dev/oauth-client-metadata.json")
        #expect(account.userID == FakeTangled.did)
        #expect(try accounts.credentials.token(for: account.id) == nil)
        let stored = try #require(try accounts.deviceCredentials.token(for: account.id))
        #expect(try OAuthSession(storageString: stored).refreshToken == tangled.current.oauthRefresh)
        #expect(tangled.count("createSession") == 0)
        #expect(tangled.count("revoke") == 0)
    }

    @Test func switchingMethodReplacesTheOldCredential() async throws {
        let first = try #require(await submit(handle: "alice.tngl.sh", password: "app-pass").finishedAccount)

        let second = try #require(await signInWithBrowser(authenticate: approve).finishedAccount)
        #expect(second.id == first.id)
        #expect(try accounts.credentials.token(for: first.id) == nil)

        let third = try #require(await submit(handle: "alice.tngl.sh", password: "app-pass").finishedAccount)
        #expect(third.oauthClientID == nil)
        #expect(try accounts.deviceCredentials.token(for: first.id) == nil)
    }

    @Test func closingTheBrowserPageIsNotAnError() async {
        let model = await signInWithBrowser { _, _ in throw CancellationError() }

        #expect(model.phase == .editing)
        #expect(model.errorMessage == nil)
        #expect(accounts.accounts.isEmpty)
    }

    @Test func rejectsAForgedRedirect() async {
        let model = await signInWithBrowser { _, scheme in
            URL(string: "\(scheme):/callback?code=x&iss=https%3A%2F%2Fauth.example.com&state=other")!
        }

        #expect(model.errorMessage == "The browser returned an unexpected sign-in response. Try again.")
        #expect(tangled.count("token") == 0)
    }

    @Test func rejectsADifferentUser() async {
        tangled.update { $0.oauthSubject = FakeTangled.owner }

        let model = await signInWithBrowser(authenticate: approve)

        #expect(model.errorMessage != nil)
        #expect(accounts.accounts.isEmpty)
    }

    @Test func suggestsAnAppPasswordWithoutServerSupport() async {
        tangled.update { $0.supportsOAuth = false }

        let model = await signInWithBrowser(authenticate: approve)

        #expect(model.errorMessage == "This server doesn't support browser sign-in. Use an app password.")
    }

    @Test func endsASessionItCannotSave() async throws {
        let device = InMemoryCredentialStore()
        device.failsToSave = true
        let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore(), deviceCredentials: device)
        let model = AddTangledAccountModel(accounts: accounts, session: tangled.session, authenticate: approve)
        model.handle = "alice.tngl.sh"

        model.submit()
        await model.waitForSubmission()

        #expect(model.errorMessage != nil)
        #expect(accounts.accounts.isEmpty)
        #expect(tangled.current.oauthRefresh == nil)
    }
}
