import AppKit
import SwiftUI

/// The Settings window.
///
/// Every pane is a grouped form, like System Settings, so the toolbar looks the same on each
/// tab. Each pane sets its own height, and the window resizes to it when switching tabs.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettingsView()
            }
            Tab("Accounts", systemImage: "person.crop.circle") {
                AccountsSettingsView()
            }
        }
    }
}

private struct GeneralSettingsView: View {
    @Environment(LaunchAtLogin.self) private var launchAtLogin
    @AppStorage(InboxStore.dotDelayKey) private var dotDelay = InboxStore.defaultDotDelay

    var body: some View {
        @Bindable var launchAtLogin = launchAtLogin

        Form {
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin.isEnabled)
            } footer: {
                if let error = launchAtLogin.lastError {
                    Text(error.localizedDescription)
                        .foregroundStyle(.red)
                }
            }

            Section {
                LabeledContent("Hide new item dot") {
                    HStack {
                        // No 0: the dot should always flash when items arrive while the inbox is open.
                        Slider(value: $dotDelay, in: 1...10, step: 1) {
                            Text("Hide new item dot")
                        } minimumValueLabel: {
                            Text("1s")
                        } maximumValueLabel: {
                            Text("10s")
                        }
                        .labelsHidden()
                        Text(dotDelayDescription)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 70, alignment: .trailing)
                    }
                }
            } footer: {
                Text("How long the menu bar dot stays after the inbox shows new items.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 190)
    }

    private var dotDelayDescription: String {
        String(localized: "After \(Int(dotDelay))s")
    }
}

private struct AccountsSettingsView: View {
    @Environment(AccountStore.self) private var accountStore
    @Environment(InboxStore.self) private var inbox
    @Environment(\.openWindow) private var openWindow

    @State private var isConfirmingRemoveAll = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                if accountStore.accounts.isEmpty {
                    Text("No accounts")
                        .foregroundStyle(.secondary)
                }
                ForEach(accountStore.accounts) { account in
                    AccountRow(account: account, problem: inbox.accountErrors[account.id]) {
                        remove(account.id)
                    }
                }
            } footer: {
                // Buttons under the list, as in System Settings > Internet Accounts.
                HStack {
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                    Spacer()
                    Button("Remove All…", role: .destructive) {
                        isConfirmingRemoveAll = true
                    }
                    .disabled(accountStore.accounts.isEmpty)
                    Button("Add Account…") {
                        NSApplication.shared.activate()
                        openWindow(id: WindowID.addAccount)
                    }
                }
                .padding(.top, 4)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 320)
        .confirmationDialog("Remove all accounts?", isPresented: $isConfirmingRemoveAll) {
            Button("Remove All", role: .destructive) { removeAll() }
        } message: {
            Text("This signs Forge Inbox out of every account on all your Macs and deletes their tokens.")
        }
    }

    private func remove(_ id: Account.ID) {
        do {
            try accountStore.remove(id)
            errorMessage = nil
            inbox.syncAdapters()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func removeAll() {
        do {
            try accountStore.removeAll()
            errorMessage = nil
            inbox.syncAdapters()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct AccountRow: View {
    let account: Account
    let problem: String?
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ServiceIcon(kind: account.kind, size: 18)
            VStack(alignment: .leading) {
                Text(verbatim: account.login)
                Text(verbatim: hostDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let problem {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help(problem)
                    .accessibilityLabel(problem)
            }
            Button("Remove", action: onRemove)
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Remove Account", role: .destructive, action: onRemove)
        }
    }

    /// "GitHub · github.com", using the web host rather than the API host.
    private var hostDescription: String {
        let host = account.baseURL.host() ?? account.baseURL.absoluteString
        let webHost = host.hasPrefix("api.") ? String(host.dropFirst(4)) : host
        return "\(account.kind.displayName) · \(webHost)"
    }
}

#Preview("Accounts") {
    let accounts = AccountStore(settings: PreviewSettings(), credentials: PreviewCredentials())
    _ = try? accounts.add(Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "heaths", userID: "1"), token: "x")
    return AccountsSettingsView()
        .environment(accounts)
        .environment(InboxStore(accounts: accounts))
}

#Preview("General") {
    GeneralSettingsView()
        .environment(LaunchAtLogin())
}

// MARK: - Preview support

/// In-memory stores so previews never touch iCloud or the Keychain.
private nonisolated final class PreviewSettings: SyncedSettingsStore, @unchecked Sendable {
    private var values: [String: Data] = [:]
    func data(forKey key: String) -> Data? { values[key] }
    func set(_ data: Data?, forKey key: String) { values[key] = data }
    var changes: AsyncStream<Void> { AsyncStream { _ in } }
}

private nonisolated struct PreviewCredentials: CredentialStore {
    func token(for accountID: UUID) throws -> String? { nil }
    func setToken(_ token: String, for accountID: UUID) throws {}
    func removeToken(for accountID: UUID) throws {}
}
