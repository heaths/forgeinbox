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
}
