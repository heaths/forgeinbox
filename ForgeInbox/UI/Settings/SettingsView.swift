import AppKit
import SwiftUI

/// The Settings window.
///
/// Every pane is a grouped form, like System Settings, so the toolbar looks the same on each
/// tab. Each pane sets its own height, and the window resizes to it when switching tabs.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab(String(localized: "General"), systemImage: "gearshape") {
                GeneralSettingsView()
            }
            Tab(String(localized: "Accounts"), systemImage: "person.crop.circle") {
                AccountsSettingsView()
            }
        }
    }
}

private struct GeneralSettingsView: View {
    @Environment(LaunchAtLogin.self) private var launchAtLogin
    @Environment(PollEngine.self) private var pollEngine
    @AppStorage(InboxStore.dotDelayKey) private var dotDelay = InboxStore.defaultDotDelay
    @AppStorage(PollEngine.baseIntervalKey) private var pollInterval = Self.seconds(IntervalPolicy.defaultBase)
    // The pop-up's natural width, so the slider below matches it at any text size or language.
    @State private var controlWidth: CGFloat?

    var body: some View {
        @Bindable var launchAtLogin = launchAtLogin

        Form {
            Section {
                LabeledContent {
                    Picker("Check for new items", selection: pollIntervalChoice) {
                        ForEach(IntervalPolicy.baseChoices, id: \.self) { interval in
                            Text(Self.everyDescription(interval)).tag(interval)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { controlWidth = $0 }
                    // Reschedule now rather than after the old interval runs out.
                    .onChange(of: pollInterval) { pollEngine.baseIntervalDidChange() }
                } label: {
                    // A second Text in the label shows as a description inside the row.
                    Text("Check for new items")
                    Text(pollIntervalDescription)
                }

                LabeledContent {
                    VStack {
                        // No 0: the dot should always flash when items arrive while the inbox is open.
                        Slider(value: $dotDelay, in: 1...10, step: 1) {
                            Text("Hide new item dot")
                        } minimumValueLabel: {
                            Text(Self.secondsDescription(1))
                        } maximumValueLabel: {
                            Text(Self.secondsDescription(10))
                        }
                        .frame(width: controlWidth)
                        .labelsHidden()
                        .accessibilityValue(dotDelayDescription)
                        Text(dotDelayDescription)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 70, alignment: .trailing)
                    }
                } label: {
                    Text("Hide new item dot")
                    Text("How long the menu bar dot stays after new items appear.")
                }
            }

            Section {
                Toggle("Launch at login", isOn: $launchAtLogin.isEnabled)
            } footer: {
                if let error = launchAtLogin.lastError {
                    Text(error.localizedDescription)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 300)
    }

    private var pollIntervalDescription: String {
        var description = String(localized: "May check less often on battery, slow networks or when a service asks. Checks right away on wake.")
        if AppConfiguration.baseIntervalOverride != nil {
            description += "\n\n" + String(localized: "⚠️ Debug builds always check every minute.")
        }
        return description
    }

    /// The saved interval as one of the offered choices; a saved value that isn't offered shows the nearest.
    private var pollIntervalChoice: Binding<Duration> {
        Binding {
            IntervalPolicy.nearestChoice(to: .seconds(pollInterval))
        } set: {
            pollInterval = Self.seconds($0)
        }
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds)
    }

    /// "Every minute", "Every 15 minutes", "Every hour", "Every 2 hours", like Mail's check interval.
    private static func everyDescription(_ interval: Duration) -> String {
        switch interval {
        case .seconds(60): String(localized: "Every minute")
        case .seconds(60 * 60): String(localized: "Every hour")
        default: String(localized: "Every \(interval.formatted(.units(allowed: [.hours, .minutes], width: .wide)))",
                        comment: "Check interval; the argument is a formatted duration, e.g. \"Every 15 minutes\".")
        }
    }

    private var dotDelayDescription: String {
        String(localized: "After \(Self.secondsDescription(dotDelay))", comment: "Hide new item dot delay; the argument is a short duration, e.g. \"After 5s\".")
    }

    /// A short, localized duration such as "5s"; the formatter handles units and plurals.
    private static func secondsDescription(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .narrow))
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
        .frame(width: 540, height: 300)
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
    let inbox = InboxStore(accounts: accounts)
    _ = try? accounts.add(Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "heaths", userID: "1"), token: "x")
    return AccountsSettingsView()
        .environment(accounts)
        .environment(inbox)
}

#Preview("General") {
    let accounts = AccountStore(settings: PreviewSettings(), credentials: PreviewCredentials())
    GeneralSettingsView()
        .environment(LaunchAtLogin())
        .environment(PollEngine.preview(inbox: InboxStore(accounts: accounts)))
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
