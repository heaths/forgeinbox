import AppKit
import GitHubKit
import GitLabKit
import SwiftUI

/// The Add Account window.
///
/// Offers GitHub and GitLab. Other services join as their adapters land, each with its own
/// trademark rules for how its name appears (see the plan's Branding section).
struct AddAccountView: View {
    @Environment(PollEngine.self) private var pollEngine
    @Environment(\.dismissWindow) private var dismissWindow

    private let accountStore: AccountStore
    @State private var service: ForgeKind = .github
    @State private var gitHubModel: AddGitHubAccountModel
    @State private var gitLabModel: AddGitLabAccountModel

    /// Takes the store directly, not from the environment, so the models exist before the
    /// window first measures its content. An empty first layout made the window too small.
    init(accountStore: AccountStore) {
        self.accountStore = accountStore
        _gitHubModel = State(initialValue: AddGitHubAccountModel(accounts: accountStore))
        _gitLabModel = State(initialValue: AddGitLabAccountModel(accounts: accountStore))
    }

    var body: some View {
        Group {
            switch service {
            case .gitlab:
                AddGitLabAccountForm(model: gitLabModel, service: $service) { close() }
            default:
                AddGitHubAccountForm(model: gitHubModel, service: $service) { close() }
            }
        }
        // A grouped form scrolls, so it can't tell the window how tall to be. Give the
        // window a minimum that fits the form; it can still grow if the user resizes it.
        .frame(minWidth: 440, minHeight: 380)
        // Start fresh each time the window opens, so old input doesn't linger.
        .onAppear {
            service = .github
            gitHubModel = AddGitHubAccountModel(accounts: accountStore)
            gitLabModel = AddGitLabAccountModel(accounts: accountStore)
        }
        .onDisappear {
            gitHubModel.cancel()
            gitLabModel.cancel()
        }
        .onChange(of: gitHubModel.phase) { _, phase in
            if case .finished = phase { finish() }
        }
        .onChange(of: gitLabModel.phase) { _, phase in
            if case .finished = phase { finish() }
        }
    }

    private func finish() {
        Task { await pollEngine.poll(.accountsChanged) }
        close()
    }

    private func close() {
        dismissWindow(id: WindowID.addAccount)
    }
}

/// Chooses the service to add.
///
/// GitLab appears as text only, with ™ at this, its most prominent mention; its trademark
/// statement is in the GitLab form.
private struct ServicePicker: View {
    @Binding var service: ForgeKind

    var body: some View {
        Picker("Service", selection: $service) {
            Text(verbatim: "GitHub").tag(ForgeKind.github)
            Text(verbatim: "GitLab™").tag(ForgeKind.gitlab)
        }
    }
}

private struct AddGitHubAccountForm: View {
    @Bindable var model: AddGitHubAccountModel
    @Binding var service: ForgeKind
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ServicePicker(service: $service)
                    Picker("Host", selection: $model.host) {
                        Text(verbatim: "GitHub.com").tag(AddGitHubAccountModel.Host.dotcom)
                        Text(verbatim: "GitHub Enterprise Server").tag(AddGitHubAccountModel.Host.enterprise)
                    }
                    if model.host == .enterprise {
                        TextField("Server", text: $model.enterpriseHost, prompt: Text(verbatim: "ghe.example.com"))
                    }
                }

                Section {
                    Picker("Sign in with", selection: $model.method) {
                        Text("Browser", comment: "Sign-in method: authorize in a web browser.").tag(AddGitHubAccountModel.Method.browser)
                        Text("Token").tag(AddGitHubAccountModel.Method.personalAccessToken)
                    }
                    .pickerStyle(.segmented)
                    methodContent
                }

                if let errorMessage = model.errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(model.phase != .editing)

            if case .waitingForAuthorization(let code) = model.phase {
                DeviceCodeView(userCode: code.userCode, verificationURL: code.verificationURL, serviceName: "GitHub")
                    .padding(.horizontal, 20)
            }

            buttons
                .padding(20)
        }
    }

    @ViewBuilder
    private var methodContent: some View {
        switch model.method {
        case .browser:
            Text("You'll enter a one-time code on GitHub to authorize Forge Inbox.")
                .foregroundStyle(.secondary)
            TextField("Client ID", text: $model.customClientID, prompt: model.hasBuiltInClientID ? Text("Optional") : Text("Required"))
            Group {
                if model.hasBuiltInClientID {
                    Text("Leave empty to use Forge Inbox's OAuth app, or enter the client ID of your own OAuth app with device flow enabled.")
                } else {
                    Text("Enter the client ID of an OAuth app on this server with device flow enabled. Your administrator can register one; no secret is needed.")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        case .personalAccessToken:
            // The prompt and help text explain why Add Account stays disabled until a token is entered.
            SecureField("Token", text: $model.personalAccessToken, prompt: Text("Paste a classic token"))
            Text("GitHub's notifications API only accepts classic tokens with the notifications scope. Fine-grained tokens won't work.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let url = model.newTokenURL {
                Link("Create a classic token on GitHub", destination: url)
                    .font(.callout)
            }
        }
    }

    /// A tooltip saying what's needed before the account can be added, or none when it can be.
    private var disabledReason: Text {
        // verbatim: an empty literal would otherwise become an empty catalog key.
        let none = Text(verbatim: "")
        if model.canSubmit { return none }
        if model.apiBaseURL == nil {
            return Text("Enter your GitHub Enterprise Server host.")
        }
        return model.method == .personalAccessToken ? Text("Paste a classic token first.") : Text("Enter an OAuth app's client ID first.")
    }

    private var buttons: some View {
        HStack {
            if model.phase == .verifying || model.phase == .requestingCode {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Button("Cancel") {
                if model.phase == .editing {
                    onCancel()
                } else {
                    model.cancel()
                }
            }
            .keyboardShortcut(.cancelAction)
            Button(model.method == .browser ? "Sign In" : "Add Account") {
                model.submit()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canSubmit)
            .help(disabledReason)
        }
    }
}

/// Shows the device-flow code and opens the forge to enter it.
struct DeviceCodeView: View {
    let userCode: String
    let verificationURL: URL
    /// The forge's name, such as "GitHub"; brand names aren't localized.
    let serviceName: String

    var body: some View {
        VStack(spacing: 10) {
            Text("Enter this code on \(serviceName):", comment: "The argument is a service name, e.g. \"Enter this code on GitHub:\"")
            Text(verbatim: userCode)
                .font(.system(.title, design: .monospaced, weight: .semibold))
                .textSelection(.enabled)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(userCode, forType: .string)
                NSWorkspace.shared.open(verificationURL)
            } label: {
                Text("Copy Code and Open \(serviceName)", comment: "Button; the argument is a service name, e.g. \"Copy Code and Open GitHub\"")
            }
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Waiting for authorization…")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Adds a GitLab.com or self-managed GitLab account with browser sign-in or a personal access token.
private struct AddGitLabAccountForm: View {
    @Bindable var model: AddGitLabAccountModel
    @Binding var service: ForgeKind
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ServicePicker(service: $service)
                    Picker("Host", selection: $model.host) {
                        Text(verbatim: "GitLab.com").tag(AddGitLabAccountModel.Host.dotcom)
                        Text("Self-managed", comment: "A GitLab instance the user's organization hosts.").tag(AddGitLabAccountModel.Host.selfManaged)
                    }
                    if model.host == .selfManaged {
                        TextField("Server", text: $model.server, prompt: Text(verbatim: "gitlab.example.com"))
                    }
                } footer: {
                    Text("Forge Inbox shows your GitLab to-dos: mentions, assignments, review requests and similar items aimed at you, not all activity.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Section {
                    Picker("Sign in with", selection: $model.method) {
                        Text("Browser", comment: "Sign-in method: authorize in a web browser.").tag(AddGitLabAccountModel.Method.browser)
                        Text("Token").tag(AddGitLabAccountModel.Method.personalAccessToken)
                    }
                    .pickerStyle(.segmented)
                    methodContent
                }

                if let errorMessage = model.errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                } footer: {
                    // Required near the first or most prominent mention of the name.
                    Text(verbatim: "GITLAB is a trademark of GitLab Inc. in the United States and other countries and regions.")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .formStyle(.grouped)
            .disabled(model.phase != .editing)

            if case .waitingForAuthorization(let code) = model.phase {
                DeviceCodeView(userCode: code.userCode, verificationURL: code.verificationURLComplete ?? code.verificationURL, serviceName: "GitLab")
                    .padding(.horizontal, 20)
            }

            buttons
                .padding(20)
        }
    }

    @ViewBuilder
    private var methodContent: some View {
        switch model.method {
        case .browser:
            Text("You'll enter a one-time code on GitLab to authorize Forge Inbox.")
                .foregroundStyle(.secondary)
            TextField("Application ID", text: $model.customClientID, prompt: model.hasBuiltInClientID ? Text("Optional") : Text("Required"))
            Group {
                if model.hasBuiltInClientID {
                    Text("Leave empty to use Forge Inbox's OAuth application, or enter the ID of your own.")
                } else {
                    Text("Enter the ID of a non-confidential OAuth application with the api scope, from your GitLab profile's Applications page or your administrator. Needs GitLab 17.9 or later.")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        case .personalAccessToken:
            SecureField("Token", text: $model.personalAccessToken, prompt: Text("Paste a personal access token"))
            Text("Use a token with the api scope.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let url = model.newTokenURL {
                Link("Create a personal access token on GitLab", destination: url)
                    .font(.callout)
            }
        }
    }

    /// A tooltip saying what's needed before the account can be added, or none when it can be.
    private var disabledReason: Text {
        if model.canSubmit { return Text(verbatim: "") }
        if model.apiBaseURL == nil {
            return Text("Enter your GitLab server.")
        }
        return model.method == .personalAccessToken ? Text("Paste a personal access token first.") : Text("Enter an OAuth application ID first.")
    }

    private var buttons: some View {
        HStack {
            if model.phase == .verifying || model.phase == .requestingCode {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Button("Cancel") {
                if model.phase == .editing {
                    onCancel()
                } else {
                    model.cancel()
                }
            }
            .keyboardShortcut(.cancelAction)
            Button(model.method == .browser ? "Sign In" : "Add Account") {
                model.submit()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canSubmit)
            .help(disabledReason)
        }
    }
}

#Preview("GitHub") {
    // An in-memory store keeps the preview away from iCloud and the Keychain.
    AddGitHubAccountForm(model: AddGitHubAccountModel(accounts: AccountStore(settings: PreviewSettings(), credentials: PreviewCredentials())),
                         service: .constant(.github)) {}
        .frame(width: 460, height: 420)
}

#Preview("GitLab") {
    AddGitLabAccountForm(model: AddGitLabAccountModel(accounts: AccountStore(settings: PreviewSettings(), credentials: PreviewCredentials())),
                         service: .constant(.gitlab)) {}
        .frame(width: 460, height: 520)
}

#Preview("Sign In Again") {
    let accounts = AccountStore(settings: PreviewSettings(), credentials: PreviewCredentials())
    SignInView(account: Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "heaths", userID: "1", oauthClientID: "app"),
                accountStore: accounts)
        .environment(PollEngine.preview(inbox: InboxStore(accounts: accounts)))
}

#Preview("Update Token") {
    let accounts = AccountStore(settings: PreviewSettings(), credentials: PreviewCredentials())
    SignInView(account: Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.com/api/v4")!, login: "heaths", userID: "2"),
                accountStore: accounts)
        .environment(PollEngine.preview(inbox: InboxStore(accounts: accounts)))
}

#Preview("Sign In Window") {
    // As the banner's window shows it: the title is in the title bar, not the content.
    let accounts = AccountStore(settings: PreviewSettings(), credentials: PreviewCredentials())
    SignInView(account: Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "heaths", userID: "1"),
               accountStore: accounts, showsTitle: false)
        .environment(PollEngine.preview(inbox: InboxStore(accounts: accounts)))
}

private nonisolated final class PreviewSettings: SyncedSettingsStore, @unchecked Sendable {
    func data(forKey key: String) -> Data? { nil }
    func set(_ data: Data?, forKey key: String) {}
    var changes: AsyncStream<Void> { AsyncStream { _ in } }
}

private nonisolated struct PreviewCredentials: CredentialStore {
    func token(for accountID: UUID) throws -> String? { nil }
    func setToken(_ token: String, for accountID: UUID) throws {}
    func removeToken(for accountID: UUID) throws {}
}
