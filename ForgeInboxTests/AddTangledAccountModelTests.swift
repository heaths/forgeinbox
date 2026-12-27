import Foundation
import Testing
@testable import ForgeInbox

@MainActor
struct AddTangledAccountModelTests {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    let tangled = FakeTangled()

    func submit(handle: String, password: String) async -> AddTangledAccountModel {
        let model = AddTangledAccountModel(accounts: accounts, session: tangled.session)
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
}
