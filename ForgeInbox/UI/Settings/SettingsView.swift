import AppKit
import os
import SwiftUI

/// The Settings window.
///
/// Every pane is a grouped form, like System Settings, so the toolbar looks the same on each
/// tab. Each pane is as tall as its content, and the window resizes to it when switching tabs.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab(String(localized: "General"), systemImage: "gearshape") {
                GeneralSettingsView()
            }
            Tab(String(localized: "Accounts"), systemImage: "person.crop.circle") {
                AccountsSettingsView()
            }
            Tab(String(localized: "About"), systemImage: "info.circle") {
                AboutSettingsView()
            }
        }
    }
}

private struct GeneralSettingsView: View {
    @Environment(LaunchAtLogin.self) private var launchAtLogin
    @Environment(PollEngine.self) private var pollEngine
    @Environment(InboxStore.self) private var inbox
    @AppStorage(SpotlightSettings.isEnabledKey) private var showsInSpotlight = true
    @AppStorage(SpotlightSettings.includesPrivateKey) private var spotlightIncludesPrivate = false
    @AppStorage(SpotlightSettings.readItemDaysKey) private var spotlightReadItemDays = SpotlightSettings.defaultReadItemDays
    @AppStorage(InboxStore.notificationDelayKey) private var notificationDelay = InboxStore.defaultNotificationDelay
    @AppStorage(PollEngine.baseIntervalKey) private var pollInterval = Self.seconds(IntervalPolicy.defaultBase)
    // The pop-up's natural width, so the slider below matches it at any text size or language.
    @State private var controlWidth: CGFloat?

    var body: some View {
        @Bindable var launchAtLogin = launchAtLogin

        Form {
            Section {
                Toggle(isOn: $launchAtLogin.isEnabled) {
                    Text("Launch at login")
                    if let error = launchAtLogin.lastError {
                        Text(error.localizedDescription)
                            .foregroundStyle(.red)
                    }
                }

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
                        // No 0: the icon should always change briefly when items arrive while the inbox is open.
                        Slider(value: $notificationDelay, in: 1...10, step: 1) {
                            Text("Hide new items notification")
                        } minimumValueLabel: {
                            Text(Self.secondsDescription(1))
                        } maximumValueLabel: {
                            Text(Self.secondsDescription(10))
                        }
                        .frame(width: controlWidth)
                        .labelsHidden()
                        .accessibilityValue(notificationDelayDescription)
                        Text(notificationDelayDescription)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 70, alignment: .trailing)
                    }
                } label: {
                    Text("Hide new items notification")
                    Text("How long the menu bar icon shows that there are new items.")
                }
            }

            Section("Spotlight") {
                Toggle("Show inbox items in Spotlight", isOn: $showsInSpotlight)
                Group {
                    Toggle(isOn: $spotlightIncludesPrivate) {
                        Text("Include private repositories")
                        Text("Includes all repositories on self-hosted servers.")
                    }
                    Picker(selection: $spotlightReadItemDays) {
                        Text("Don't keep").tag(0)
                        Text("1 week").tag(7)
                        Text("2 weeks").tag(14)
                        Text("1 month").tag(30)
                        Text("3 months").tag(90)
                    } label: {
                        Text("Keep read items")
                        Text("Unread items always stay in Spotlight.")
                    }
                }
                .disabled(!showsInSpotlight)
            }
            .onChange(of: showsInSpotlight) { inbox.spotlightSettingsDidChange() }
            .onChange(of: spotlightIncludesPrivate) { inbox.spotlightSettingsDidChange() }
            .onChange(of: spotlightReadItemDays) { inbox.spotlightSettingsDidChange() }
        }
        .settingsPane()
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

    private var notificationDelayDescription: String {
        String(localized: "After \(Self.secondsDescription(notificationDelay))", comment: "Hide new items notification delay; the argument is a short duration, e.g. \"After 5s\".")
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
    @State private var signingIn: Account?
    // Measured from the tallest row, so the list fits `visibleRows` at any text size.
    @State private var rowHeight: CGFloat?

    /// How many accounts the list shows before it scrolls.
    private static let visibleRows = 6

    var body: some View {
        Form {
            Section {
                if accountStore.accounts.isEmpty {
                    Text("No Accounts")
                        .foregroundStyle(.secondary)
                } else {
                    // Only the list scrolls, so the buttons below always show.
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(accountStore.accounts) { account in
                                if account.id != accountStore.accounts.first?.id {
                                    Divider()
                                }
                                AccountRow(account: account, problem: inbox.accountErrors[account.id]) {
                                    signingIn = account
                                } onRemove: {
                                    remove(account.id)
                                }
                                .padding(.vertical, 6)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeight = max(rowHeight ?? 0, $0) }
                            }
                        }
                    }
                    // The pane turns scrolling off for the whole form; turn it back on here.
                    .scrollDisabled(false)
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: rowHeight.map { $0 * CGFloat(Self.visibleRows) })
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
        .settingsPane()
        .sheet(item: $signingIn) { account in
            SignInView(account: account, accountStore: accountStore)
        }
        .confirmationDialog("Remove all accounts?", isPresented: $isConfirmingRemoveAll) {
            Button("Remove All", role: .destructive) { removeAll() }
        } message: {
            Text("This signs Forge Inbox out of every account on all your Macs and deletes their tokens.")
        }
    }

    private func remove(_ id: Account.ID) {
        do {
            try accountStore.remove(id)
            Logger.UI.auth.info("Removed account \(id, privacy: .public)")
            errorMessage = nil
            inbox.syncAdapters()
        } catch {
            Logger.UI.auth.error("Couldn't remove account \(id, privacy: .public): \(error.logDescription, privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }

    private func removeAll() {
        do {
            try accountStore.removeAll()
            Logger.UI.auth.info("Removed all accounts")
            errorMessage = nil
            inbox.syncAdapters()
        } catch {
            Logger.UI.auth.error("Couldn't remove all accounts: \(error.logDescription, privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }
}

private struct AboutSettingsView: View {
    @Environment(\.openURL) private var openURL
    var buildInfo: BuildInfo = .main

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                        .accessibilityHidden(true)
                    Text(verbatim: "Forge Inbox")
                        .font(.title2.bold())
                    VStack(spacing: 2) {
                        Text(verbatim: buildInfo.versionDescription)
                            .textSelection(.enabled)
                        if let buildDate = buildInfo.buildDate {
                            // The date only, in UTC, so it's the same everywhere for one build.
                            Text(buildDate.formatted(Date.FormatStyle(date: .long, time: .omitted, timeZone: .gmt)))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout)
                    Button("Get Support") {
                        openURL(AppConfiguration.supportURL)
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } footer: {
                LogoCredits()
            }
        }
        .settingsPane()
    }
}

// MARK: - Pane sizing

private extension View {
    /// Styles a form as a Settings pane that is as tall as its content and never scrolls.
    func settingsPane() -> some View {
        modifier(SettingsPane())
    }
}

private struct SettingsPane: ViewModifier {
    func body(content: Content) -> some View {
        content
            .formStyle(.grouped)
            // Nothing scrolls under the toolbar, so it has nothing to redraw when the pane is swapped.
            .scrollDisabled(true)
            .hidingTopScrollEdgeEffect()
            // Pin the toolbar background so a scroll view in the new pane can't toggle it while tabs switch.
            .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
            // A fixed width: a grouped form caps its sections' width, so a wider window only adds margins.
            .frame(width: 540)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension View {
    /// Hides the top scroll edge effect where the OS has one.
    @ViewBuilder
    func hidingTopScrollEdgeEffect() -> some View {
        if #available(macOS 26, *) {
            scrollEdgeEffectHidden(true, for: .top)
        } else {
            self
        }
    }
}

/// Shows a self-hosted account's items in Spotlight even when private ones are left out.
private struct SpotlightPrivateItemsToggle: View {
    @Environment(InboxStore.self) private var inbox
    @AppStorage(SpotlightSettings.isEnabledKey) private var showsInSpotlight = true
    @AppStorage(SpotlightSettings.includesPrivateKey) private var includesPrivate = false
    @AppStorage private var includesAccount: Bool

    init(accountID: Account.ID) {
        _includesAccount = AppStorage(wrappedValue: false, SpotlightSettings.includesPrivateKey(for: accountID))
    }

    var body: some View {
        if showsInSpotlight {
            // On and dimmed when the General setting already includes every account.
            Toggle("Show in Spotlight", isOn: includesPrivate ? .constant(true) : $includesAccount)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(includesPrivate)
                .onChange(of: includesAccount) { inbox.spotlightSettingsDidChange() }
        }
    }
}

private struct AccountRow: View {
    let account: Account
    let problem: AccountProblem?
    let onSignIn: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ServiceIcon(kind: account.kind, size: 18)
            VStack(alignment: .leading) {
                Text(verbatim: account.login)
                Text(verbatim: "\(account.kind.displayName) · \(account.webHost)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let problem, problem.requiresSignIn {
                    Label(signInProblem, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help(problem.message)
                        .accessibilityLabel(problem.message)
                }
                if account.isSelfHosted {
                    SpotlightPrivateItemsToggle(accountID: account.id)
                }
            }
            Spacer()
            if let problem {
                if problem.requiresSignIn {
                    Button(signInTitle, action: onSignIn)
                } else {
                    // Temporary problems, like being offline, need nothing from the user.
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .help(problem.message)
                        .accessibilityLabel(problem.message)
                }
            }
            Button("Remove", action: onRemove)
        }
        .padding(.vertical, 2)
        .contextMenu {
            // Always offered, so a token can be replaced before it expires.
            Button(signInTitle, action: onSignIn)
            Divider()
            Button("Remove Account", role: .destructive, action: onRemove)
        }
    }

    private var signInTitle: LocalizedStringKey { account.signInActionTitle }

    private var signInProblem: LocalizedStringKey {
        guard account.oauthClientID != nil else { return "Token expired or revoked" }
        // Its session isn't shared between Macs, so there may never have been one here.
        return account.kind == .tangled ? "Sign in on this Mac" : "Sign-in expired"
    }
}

// MARK: - Preview support

#Preview("General") {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    let inbox = InboxStore(accounts: accounts)
    GeneralSettingsView()
        .environment(LaunchAtLogin())
        .environment(inbox)
        .environment(PollEngine.preview(inbox: inbox))
}

#Preview("Accounts (empty)") {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    AccountsSettingsView()
        .environment(accounts)
        .environment(InboxStore(accounts: accounts))
}

#Preview("Accounts") {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    let inbox = InboxStore(accounts: accounts)
    _ = try? accounts.add(Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "heaths", userID: "1"), token: "x")
    _ = try? accounts.add(Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.example.com/api/v4")!, login: "heaths", userID: "2"), token: "x")
    return AccountsSettingsView()
        .environment(accounts)
        .environment(inbox)
}

#Preview("Accounts (scrolling)") {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    let inbox = InboxStore(accounts: accounts)
    // More than the list shows at once, so it scrolls.
    let max = ForgeKind.allCases.count
    for i in 1...max * 2 {
        let kind = ForgeKind.allCases[i % max]
        _ = try? accounts.add(
            Account(
                kind: kind,
                baseURL: URL(string: "https://api.\(kind).com")!,
                login: "user\(i)",
                userID: "\(i)"
            ),
            token: "x"
        )
    }
    return AccountsSettingsView()
        .environment(accounts)
        .environment(inbox)
}

#Preview("Accounts (problems)") {
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())
    let github = URL(string: "https://api.github.com")!
    let oauth = try! accounts.add(Account(kind: .github, baseURL: github, login: "heaths", userID: "1", oauthClientID: "app"), token: "x")
    let token = try! accounts.add(Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.com/api/v4")!, login: "heaths", userID: "2"), token: "x")
    let offline = try! accounts.add(Account(kind: .github, baseURL: github, login: "octocat", userID: "3"), token: "x")
    let inbox = InboxStore.preview(accounts: accounts, items: [], fetchErrors: [
        oauth.id: "GitHub no longer accepts this sign-in. Sign in again.",
        token.id: "The GitLab token is invalid or was revoked.",
        offline.id: "The Internet connection appears to be offline.",
    ], signInErrors: [oauth.id, token.id])
    return AccountsSettingsView()
        .environment(accounts)
        .environment(inbox)
        .environment(PollEngine.preview(inbox: inbox))
}

#Preview("About") {
    AboutSettingsView(buildInfo: BuildInfo(version: "0.2.0", commit: "e8f54c3a", buildDate: .now))
}
