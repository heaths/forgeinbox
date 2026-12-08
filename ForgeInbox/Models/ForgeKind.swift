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
    /// GitLab's trademark guidelines forbid its logo in third-party UIs, and Forgejo's logo
    /// license hasn't been found. Those services show their name only, with no substitute glyph.
    var allowsLogo: Bool {
        switch self {
        case .gitlab, .forgejo: false
        case .github, .gitea, .codeberg, .tangled: true
        }
    }
}
