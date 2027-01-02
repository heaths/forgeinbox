import AppKit
import GitHubKit
import GitLabKit
import SwiftUI

/// The Add Account window.
///
/// Offers GitHub, GitLab, Gitea, Forgejo, Codeberg and Tangled, each with its own trademark rules for
/// how its name appears (see the plan's Branding section).
struct AddAccountView: View {
    @Environment(PollEngine.self) private var pollEngine
    @Environment(\.dismissWindow) private var dismissWindow

    private let accountStore: AccountStore
    @State private var service: ForgeKind = .github
    @State private var gitHubModel: AddGitHubAccountModel
    @State private var gitLabModel: AddGitLabAccountModel
    @State private var giteaModel: AddGiteaAccountModel
    @State private var tangledModel: AddTangledAccountModel
    /// Whether to show a self-hosted account's items in Spotlight.
    @State private var showsInSpotlight = false

    /// Takes the store directly, not from the environment, so the models exist before the
    /// window first measures its content. An empty first layout made the window too small.
    init(accountStore: AccountStore) {
        self.accountStore = accountStore
        _gitHubModel = State(initialValue: AddGitHubAccountModel(accounts: accountStore))
        _gitLabModel = State(initialValue: AddGitLabAccountModel(accounts: accountStore))
        _giteaModel = State(initialValue: AddGiteaAccountModel(accounts: accountStore))
        _tangledModel = State(initialValue: AddTangledAccountModel(accounts: accountStore))
    }

    var body: some View {
        Group {
            switch service {
            case .gitlab:
                AddGitLabAccountForm(model: gitLabModel, service: $service, showsInSpotlight: $showsInSpotlight) { close() }
            case .gitea, .forgejo, .codeberg:
                AddGiteaAccountForm(model: giteaModel, service: $service, showsInSpotlight: $showsInSpotlight) { close() }
            case .tangled:
                AddTangledAccountForm(model: tangledModel, service: $service) { close() }
            case .github:
                AddGitHubAccountForm(model: gitHubModel, service: $service, showsInSpotlight: $showsInSpotlight) { close() }
            }
        }
        .addAccountPane()
        // Start fresh each time the window opens, so old input doesn't linger.
        .onAppear {
            service = .github
            showsInSpotlight = false
            gitHubModel = AddGitHubAccountModel(accounts: accountStore)
            gitLabModel = AddGitLabAccountModel(accounts: accountStore)
            giteaModel = AddGiteaAccountModel(accounts: accountStore)
            tangledModel = AddTangledAccountModel(accounts: accountStore)
        }
        .onDisappear {
            gitHubModel.cancel()
            gitLabModel.cancel()
            giteaModel.cancel()
            tangledModel.cancel()
        }
        .onChange(of: service) { _, service in
            // One model serves the three services that share Gitea's API.
            if [.gitea, .forgejo, .codeberg].contains(service), giteaModel.service != service {
                giteaModel.service = service
            }
        }
        .onChange(of: gitHubModel.phase) { _, phase in
            if case .finished(let account) = phase { finish(account) }
        }
        .onChange(of: gitLabModel.phase) { _, phase in
            if case .finished(let account) = phase { finish(account) }
        }
        .onChange(of: giteaModel.phase) { _, phase in
            if case .finished(let account) = phase { finish(account) }
        }
        .onChange(of: tangledModel.phase) { _, phase in
            if case .finished(let account) = phase { finish(account) }
        }
    }

    private func finish(_ account: Account) {
        // Before the first poll, which adds the account's items.
        if account.isSelfHosted {
            UserDefaults.standard.set(showsInSpotlight, forKey: SpotlightSettings.includesPrivateKey(for: account.id))
        }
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
            Text(verbatim: "Gitea").tag(ForgeKind.gitea)
            Text(verbatim: "Forgejo").tag(ForgeKind.forgejo)
            Text(verbatim: "Codeberg").tag(ForgeKind.codeberg)
            Text(verbatim: "Tangled").tag(ForgeKind.tangled)
        }
    }
}

/// Offers to show a self-hosted server's items in Spotlight, which leaves out private ones by default.
private struct SpotlightSection: View {
    @Binding var isOn: Bool
    @AppStorage(SpotlightSettings.isEnabledKey) private var isEnabled = true
    @AppStorage(SpotlightSettings.includesPrivateKey) private var includesPrivate = false

    var body: some View {
        if isEnabled {
            Section {
                Toggle(isOn: includesPrivate ? .constant(true) : $isOn) {
                    Text("Show in Spotlight")
                    if includesPrivate {
                        Text("Your Spotlight settings include private repositories for every account.")
                    } else {
                        Text("Forge Inbox treats every repository on this server as private.")
                    }
                }
                .disabled(includesPrivate)
            }
        }
    }
}

private struct AddGitHubAccountForm: View {
    @Bindable var model: AddGitHubAccountModel
    @Binding var service: ForgeKind
    @Binding var showsInSpotlight: Bool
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

                if model.host == .enterprise {
                    SpotlightSection(isOn: $showsInSpotlight)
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
            WaitingForAuthorizationLabel()
        }
        .frame(maxWidth: .infinity)
    }
}

/// Shows that sign-in continues in the browser.
struct WaitingForAuthorizationLabel: View {
    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text("Waiting for authorization…")
                .foregroundStyle(.secondary)
        }
    }
}

/// Shows that sign-in continues in the browser, and opens the page again if it was closed.
struct BrowserAuthorizationView: View {
    let url: URL
    /// The forge's name, such as "Codeberg"; brand names aren't localized.
    let serviceName: String

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 10) {
            Text("Approve Forge Inbox on \(serviceName) in your browser.", comment: "The argument is a service name, e.g. \"Approve Forge Inbox on Codeberg in your browser.\"")
            Button {
                openURL(url)
            } label: {
                Text("Open \(serviceName) Again", comment: "Button; the argument is a service name, e.g. \"Open Codeberg Again\"")
            }
            WaitingForAuthorizationLabel()
        }
        .frame(maxWidth: .infinity)
    }
}

/// Adds a Gitea, Forgejo or Codeberg account with browser sign-in or an access token.
private struct AddGiteaAccountForm: View {
    @Bindable var model: AddGiteaAccountModel
    @Binding var service: ForgeKind
    @Binding var showsInSpotlight: Bool
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ServicePicker(service: $service)
                    if model.service == .gitea {
                        Picker("Host", selection: $model.host) {
                            Text(verbatim: "gitea.com").tag(AddGiteaAccountModel.Host.hosted)
                            Text("Self-hosted", comment: "A Gitea instance the user or their organization runs.").tag(AddGiteaAccountModel.Host.selfHosted)
                        }
                    }
                    if !model.isHosted {
                        TextField("Server", text: $model.server, prompt: Text(verbatim: "git.example.com"))
                    }
                } footer: {
                    if !model.isHosted {
                        Text("Forge Inbox detects whether the server runs Gitea or Forgejo.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                Section {
                    Picker("Sign in with", selection: $model.method) {
                        Text("Browser", comment: "Sign-in method: authorize in a web browser.").tag(AddGiteaAccountModel.Method.browser)
                        Text("Token").tag(AddGiteaAccountModel.Method.accessToken)
                    }
                    .pickerStyle(.segmented)
                    methodContent
                }

                if !model.isHosted {
                    SpotlightSection(isOn: $showsInSpotlight)
                }

                if let errorMessage = model.errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                } footer: {
                    if model.service == .codeberg {
                        // Codeberg asks for this notice wherever its name or logo is used.
                        Text(verbatim: "Codeberg and the Codeberg Logo are trademarks of Codeberg e.V.")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        LogoCredits(kinds: [model.service])
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(model.phase != .editing)

            if case .waitingForBrowser(let url) = model.phase {
                BrowserAuthorizationView(url: url, serviceName: model.service.displayName)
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
            Text("You'll approve Forge Inbox in your browser.")
                .foregroundStyle(.secondary)
            TextField("Client ID", text: $model.customClientID, prompt: model.hasBuiltInClientID ? Text("Optional") : Text("Required"))
            Group {
                if model.hasBuiltInClientID {
                    Text("Leave empty to use Forge Inbox's OAuth application, or enter the client ID of your own.")
                } else {
                    Text("Enter the client ID of an OAuth application with the redirect URI http://127.0.0.1/ and Confidential Client unchecked. Create one in your account's Applications settings; no secret is needed.")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            if !model.hasBuiltInClientID, let url = model.newTokenURL {
                Link("Open Applications settings", destination: url)
                    .font(.callout)
            }
        case .accessToken:
            SecureField("Token", text: $model.accessToken, prompt: Text("Paste an access token"))
            Text("Use a token with read and write access to notifications and read access to user.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let url = model.newTokenURL {
                Link("Create an access token", destination: url)
                    .font(.callout)
            }
        }
    }

    /// A tooltip saying what's needed before the account can be added, or none when it can be.
    private var disabledReason: Text {
        if model.canSubmit { return Text(verbatim: "") }
        if model.apiBaseURL == nil {
            return Text("Enter your server.")
        }
        return model.method == .accessToken ? Text("Paste an access token first.") : Text("Enter an OAuth application's client ID first.")
    }

    private var buttons: some View {
        HStack {
            if model.phase == .verifying {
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

/// Adds a GitLab.com or self-managed GitLab account with browser sign-in or a personal access token.
private struct AddGitLabAccountForm: View {
    @Bindable var model: AddGitLabAccountModel
    @Binding var service: ForgeKind
    @Binding var showsInSpotlight: Bool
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

                if model.host == .selfManaged {
                    SpotlightSection(isOn: $showsInSpotlight)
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

/// Adds a Tangled account with an ATProto handle and browser sign-in or an app password.
struct AddTangledAccountForm: View {
    @Bindable var model: AddTangledAccountModel
    @Binding var service: ForgeKind
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ServicePicker(service: $service)
                }

                Section {
                    TextField("Handle", text: $model.handle, prompt: Text(verbatim: "alice.tngl.sh"))
                        .autocorrectionDisabled()
                    // The domains are examples of what to type; many people don't know that their
                    // Bluesky account works here.
                    Text("Your ATProto handle, which includes Bluesky (alice.bsky.social) and Tangled (alice.tngl.sh) accounts.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Picker("Sign in with", selection: $model.method) {
                        Text("Browser", comment: "Sign-in method: authorize in a web browser.").tag(AddTangledAccountModel.Method.browser)
                        Text("App password").tag(AddTangledAccountModel.Method.appPassword)
                    }
                    .pickerStyle(.segmented)
                    switch model.method {
                    case .browser:
                        Text("You'll approve Forge Inbox in your browser.")
                            .foregroundStyle(.secondary)
                        Self.browserHelp
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    case .appPassword:
                        AppPasswordField(password: $model.appPassword)
                        AppPasswordField.help
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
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

            if model.phase == .waitingForBrowser {
                WaitingForAuthorizationLabel()
            }

            buttons
                .padding(20)
        }
    }

    /// Says what browser sign-in allows and how long it lasts.
    static var browserHelp: Text {
        Text("Forge Inbox can only read your Tangled notifications and mark them read. This works on this Mac only, and you'll need to sign in again at least every two weeks.")
    }

    /// A tooltip saying what's needed before the account can be added, or none when it can be.
    private var disabledReason: Text {
        if model.canSubmit { return Text(verbatim: "") }
        return model.method == .browser ? Text("Enter your handle first.") : Text("Enter your handle and app password first.")
    }

    private var buttons: some View {
        HStack {
            if model.phase == .verifying {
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

/// The app password field and its help text, shared by Add Account and Update Token.
struct AppPasswordField: View {
    @Binding var password: String

    var body: some View {
        SecureField("App password", text: $password, prompt: Text(verbatim: "xxxx-xxxx-xxxx-xxxx"))
    }

    /// Says where to get an app password and what it allows.
    static var help: Text {
        Text("Create an app password in your account's settings; don't use your main password. It gives Forge Inbox broader access than it needs.")
    }
}

private extension View {
    /// Makes a form as tall as its content, so the window always shows all of it, trademark notices included.
    func addAccountPane() -> some View {
        scrollDisabled(true)
            .frame(width: 460)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview("GitHub") {
    // An in-memory store keeps the preview away from iCloud and the Keychain.
    AddGitHubAccountForm(model: AddGitHubAccountModel(accounts: AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())),
                         service: .constant(.github), showsInSpotlight: .constant(false)) {}
        .addAccountPane()
}

#Preview("GitLab") {
    AddGitLabAccountForm(model: AddGitLabAccountModel(accounts: AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())),
                         service: .constant(.gitlab), showsInSpotlight: .constant(false)) {}
        .addAccountPane()
}

#Preview("GitLab (self-managed)") {
    let model = AddGitLabAccountModel(accounts: AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore()))
    model.host = .selfManaged
    return AddGitLabAccountForm(model: model, service: .constant(.gitlab), showsInSpotlight: .constant(false)) {}
        .addAccountPane()
}

#Preview("Gitea (self-hosted)") {
    let model = AddGiteaAccountModel(accounts: AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore()))
    model.service = .gitea
    model.host = .selfHosted
    return AddGiteaAccountForm(model: model, service: .constant(.gitea), showsInSpotlight: .constant(false)) {}
        .addAccountPane()
}

#Preview("Codeberg") {
    let model = AddGiteaAccountModel(accounts: AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore()))
    model.service = .codeberg
    return AddGiteaAccountForm(model: model, service: .constant(.codeberg), showsInSpotlight: .constant(false)) {}
        .addAccountPane()
}

#Preview("Tangled") {
    AddTangledAccountForm(model: AddTangledAccountModel(accounts: AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())),
                          service: .constant(.tangled)) {}
        .addAccountPane()
}

#Preview("Tangled App Password") {
    let model = AddTangledAccountModel(accounts: AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore()))
    model.method = .appPassword
    return AddTangledAccountForm(model: model, service: .constant(.tangled)) {}
        .addAccountPane()
}

#Preview("Sign In Again") {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    SignInView(account: Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "heaths", userID: "1", oauthClientID: "app"),
                accountStore: accounts)
        .environment(PollEngine.preview(inbox: InboxStore(accounts: accounts)))
}

#Preview("Sign In Again (Tangled)") {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    SignInView(account: Account(kind: .tangled, baseURL: URL(string: "https://tangled.org")!, login: "alice.tngl.sh", userID: "did:plc:alice",
                                oauthClientID: AppConfiguration.tangledClientID),
               accountStore: accounts)
        .environment(PollEngine.preview(inbox: InboxStore(accounts: accounts)))
}

#Preview("Update Token") {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    SignInView(account: Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.com/api/v4")!, login: "heaths", userID: "2"),
                accountStore: accounts)
        .environment(PollEngine.preview(inbox: InboxStore(accounts: accounts)))
}

#Preview("Update App Password") {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    SignInView(account: Account(kind: .tangled, baseURL: URL(string: "https://tangled.org")!, login: "alice.tngl.sh", userID: "did:plc:alice"),
               accountStore: accounts)
        .environment(PollEngine.preview(inbox: InboxStore(accounts: accounts)))
}

#Preview("Sign In Window") {
    // As the banner's window shows it: the title is in the title bar, not the content.
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    SignInView(account: Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "heaths", userID: "1"),
               accountStore: accounts, showsTitle: false)
        .environment(PollEngine.preview(inbox: InboxStore(accounts: accounts)))
}
