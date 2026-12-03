import AppKit
import GitHubKit
import SwiftUI

/// The Add Account window.
///
/// Only GitHub is offered for now. Other services join as their adapters land, each with
/// its own trademark rules for how its name appears (see the plan's Branding section).
struct AddAccountView: View {
    @Environment(PollEngine.self) private var pollEngine
    @Environment(\.dismissWindow) private var dismissWindow

    private let accountStore: AccountStore
    @State private var model: AddGitHubAccountModel

    /// Takes the store directly, not from the environment, so the model exists before the
    /// window first measures its content. An empty first layout made the window too small.
    init(accountStore: AccountStore) {
        self.accountStore = accountStore
        _model = State(initialValue: AddGitHubAccountModel(accounts: accountStore))
    }

    var body: some View {
        AddGitHubAccountForm(model: model) { close() }
            // A grouped form scrolls, so it can't tell the window how tall to be. Give the
            // window a minimum that fits the form; it can still grow if the user resizes it.
            .frame(minWidth: 440, minHeight: 380)
            // Start fresh each time the window opens, so old input doesn't linger.
            .onAppear { model = AddGitHubAccountModel(accounts: accountStore) }
            .onDisappear { model.cancel() }
            .onChange(of: model.phase) { _, phase in
            if case .finished = phase {
                Task { await pollEngine.poll(.accountsChanged) }
                close()
            }
        }
    }

    private func close() {
        dismissWindow(id: WindowID.addAccount)
    }
}

private struct AddGitHubAccountForm: View {
    @Bindable var model: AddGitHubAccountModel
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    LabeledContent("Service") {
                        HStack(spacing: 6) {
                            ServiceIcon(kind: .github, size: 16)
                            Text(verbatim: "GitHub")
                        }
                    }
                    Picker("Host", selection: $model.host) {
                        Text(verbatim: "GitHub.com").tag(AddGitHubAccountModel.Host.dotcom)
                        Text(verbatim: "GitHub Enterprise Server").tag(AddGitHubAccountModel.Host.enterprise)
                    }
                    if model.host == .enterprise {
                        TextField("Server", text: $model.enterpriseHost, prompt: Text(verbatim: "ghe.example.com"))
                    }
                }

                Section {
                    if model.isBrowserSignInAvailable {
                        Picker("Sign in with", selection: $model.method) {
                            Text("Browser", comment: "Sign-in method: authorize in a web browser.").tag(AddGitHubAccountModel.Method.browser)
                            Text("Token").tag(AddGitHubAccountModel.Method.personalAccessToken)
                        }
                        .pickerStyle(.segmented)
                    }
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
                DeviceCodeView(code: code)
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
        return model.method == .personalAccessToken ? Text("Paste a classic token first.") : none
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

/// Shows the device-flow code and opens GitHub to enter it.
private struct DeviceCodeView: View {
    let code: DeviceCode

    var body: some View {
        VStack(spacing: 10) {
            Text("Enter this code on GitHub:")
            Text(verbatim: code.userCode)
                .font(.system(.title, design: .monospaced, weight: .semibold))
                .textSelection(.enabled)
            Button("Copy Code and Open GitHub") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code.userCode, forType: .string)
                NSWorkspace.shared.open(code.verificationURL)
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

#Preview {
    // An in-memory store keeps the preview away from iCloud and the Keychain.
    AddGitHubAccountForm(model: AddGitHubAccountModel(accounts: AccountStore(settings: PreviewSettings(), credentials: PreviewCredentials()))) {}
        .frame(width: 460, height: 420)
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
