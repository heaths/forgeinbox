import Foundation

/// A kind of forge service that accounts can connect to.
///
/// `nonisolated` opts out of the target's default `MainActor` isolation so adapters,
/// which run off the main actor, can use these values freely.
nonisolated enum ForgeKind: String, Codable, CaseIterable, Sendable {
    case github
    case gitlab
    case gitea
    case forgejo
    case codeberg
    case tangled

    /// The service's name as shown in the UI.
    var displayName: String {
        switch self {
        case .github: "GitHub"
        case .gitlab: "GitLab"
        case .gitea: "Gitea"
        case .forgejo: "Forgejo"
        case .codeberg: "Codeberg"
        case .tangled: "Tangled"
        }
    }

    /// Whether the service's logo may appear in the UI.
    ///
    /// GitLab's trademark guidelines forbid its logo in third-party UIs, so it shows its name
    /// only, with no substitute glyph. Forgejo's logo is CC BY-SA 4.0 and may be shown
    /// unmodified with attribution.
    var allowsLogo: Bool {
        switch self {
        case .gitlab: false
        case .github, .gitea, .forgejo, .codeberg, .tangled: true
        }
    }

    /// What the service's adapter supports. Here rather than on the adapter so views can use it too.
    var capabilities: AdapterCapabilities {
        switch self {
        case .github: [.markRead, .markAllRead, .markRepositoryRead, .markReadOnOpen]
        // A to-do is work to finish, so opening one doesn't mark it done. Repository-wide mark
        // read falls back to one item at a time, which keeps newer to-dos.
        case .gitlab: [.markRead, .markAllRead, .marksDone]
        case .gitea, .forgejo, .codeberg: [.markRead, .markAllRead, .markRepositoryRead, .unreadCount, .markReadOnOpen]
        // Repository-wide mark read falls back to one item at a time, which keeps newer notifications.
        case .tangled: [.markRead, .markAllRead, .markReadOnOpen]
        }
    }
}
