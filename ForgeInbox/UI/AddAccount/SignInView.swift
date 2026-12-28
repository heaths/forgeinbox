import SwiftUI

/// Signs in to an account again, or replaces its personal access token.
///
/// Shown as a sheet in Settings and in its own window from the menu bar banner, which closes
/// when the user switches to the browser. The account's server and sign-in method are fixed, so
/// they show as plain text; switching between browser sign-in and a token means removing the
/// account and adding it again.
struct SignInView: View {
    private enum Model {
        case github(AddGitHubAccountModel)
        case gitlab(AddGitLabAccountModel)
        case gitea(AddGiteaAccountModel)
        case tangled(AddTangledAccountModel)
    }

    let account: Account
    /// Whether to show the title in the content, as a sheet has no title bar.
    let showsTitle: Bool
    @State private var model: Model

    init(account: Account, accountStore: AccountStore, showsTitle: Bool = true) {
        self.account = account
        self.showsTitle = showsTitle
        let model: Model = switch account.kind {
        case .github: .github(AddGitHubAccountModel(reauthenticating: account, accounts: accountStore))
        case .gitlab: .gitlab(AddGitLabAccountModel(reauthenticating: account, accounts: accountStore))
        case .gitea, .forgejo, .codeberg: .gitea(AddGiteaAccountModel(reauthenticating: account, accounts: accountStore))
        case .tangled: .tangled(AddTangledAccountModel(reauthenticating: account, accounts: accountStore))
        }
        _model = State(initialValue: model)
    }

    var body: some View {
        switch model {
        case .github(let model): SignInContent(account: account, model: model, showsTitle: showsTitle)
        case .gitlab(let model): SignInContent(account: account, model: model, showsTitle: showsTitle)
        case .gitea(let model): SignInContent(account: account, model: model, showsTitle: showsTitle)
        case .tangled(let model): SignInContent(account: account, model: model, showsTitle: showsTitle)
        }
    }
}

private struct SignInContent<Model: SignInModel>: View {
    let account: Account
    @Bindable var model: Model
    let showsTitle: Bool

    @Environment(PollEngine.self) private var pollEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    LabeledContent("Account") { Text(verbatim: account.login) }
                    LabeledContent("Server") { Text(verbatim: account.webHost) }
                } header: {
                    if showsTitle {
                        Text(title)
                            .font(.headline)
                    }
                }

                Section {
                    if model.usesBrowser {
                        browserContent
                    } else {
                        tokenContent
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
            .disabled(!model.isEditing)

            if let code = model.pendingCode {
                DeviceCodeView(userCode: code.userCode, verificationURL: code.verificationURL, serviceName: serviceName)
                    .padding(.horizontal, 20)
            } else if let url = model.pendingBrowserURL {
                BrowserAuthorizationView(url: url, serviceName: serviceName)
                    .padding(.horizontal, 20)
            } else if model.isWaitingForBrowser {
                WaitingForAuthorizationLabel()
            }

            buttons
                .padding(20)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .navigationTitle(title)
        .onChange(of: model.finishedAccount) { _, finished in
            guard let finished else { return }
            Task { await pollEngine.credentialsChanged(for: finished.id) }
            dismiss()
        }
        .onDisappear { model.cancel() }
    }

    private var title: LocalizedStringKey {
        model.usesBrowser ? "Sign In Again" : "Update Token"
    }

    /// The forge's name for messages; brand names aren't localized.
    private var serviceName: String {
        account.kind.displayName
    }

    @ViewBuilder
    private var browserContent: some View {
        switch account.kind {
        case .gitlab: Text("You'll enter a one-time code on GitLab to authorize Forge Inbox.")
        case .gitea, .forgejo, .codeberg: Text("You'll approve Forge Inbox in your browser.")
        case .tangled:
            Text("You'll approve Forge Inbox in your browser.")
            AddTangledAccountForm.browserHelp
                .font(.callout)
                .foregroundStyle(.secondary)
        default: Text("You'll enter a one-time code on GitHub to authorize Forge Inbox.")
        }
    }

    // The link comes first: the old token no longer works, so the user needs a new one.
    @ViewBuilder
    private var tokenContent: some View {
        if let url = model.newTokenURL {
            switch account.kind {
            case .gitlab: Link("Create a personal access token on GitLab", destination: url)
            case .gitea, .forgejo, .codeberg: Link("Create an access token", destination: url)
            default: Link("Create a classic token on GitHub", destination: url)
            }
        }
        if account.kind == .tangled {
            AppPasswordField(password: $model.personalAccessToken)
        } else {
            SecureField("Token", text: $model.personalAccessToken, prompt: Text("Paste the new token"))
        }
        Group {
            switch account.kind {
            case .gitlab: Text("Use a token with the api scope.")
            case .tangled: AppPasswordField.help
            case .gitea, .forgejo, .codeberg: Text("Use a token with read and write access to notifications and read access to user.")
            default: Text("GitHub's notifications API only accepts classic tokens with the notifications scope. Fine-grained tokens won't work.")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private var buttons: some View {
        HStack {
            if model.isWorking {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Button("Cancel") {
                if model.isEditing {
                    dismiss()
                } else {
                    model.cancel()
                }
            }
            .keyboardShortcut(.cancelAction)
            Button(model.usesBrowser ? "Sign In" : "Update") {
                model.submit()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canSubmit)
        }
    }
}

extension Account {
    /// The action that gets the account a working token: "Sign In…" for OAuth, "Update Token…"
    /// for a personal access token.
    var signInActionTitle: LocalizedStringKey {
        oauthClientID == nil ? "Update Token…" : "Sign In…"
    }
}

/// The window the menu bar banner opens to sign in to an account again.
struct SignInWindow: View {
    let accountID: Account.ID?

    @Environment(AccountStore.self) private var accountStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let account = accountStore.accounts.first(where: { $0.id == accountID }) {
            SignInView(account: account, accountStore: accountStore, showsTitle: false)
        } else {
            // Removed, perhaps on another Mac, while the window was open.
            Color.clear
                .frame(width: 1, height: 1)
                .onAppear { dismiss() }
        }
    }
}
