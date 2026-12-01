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
}
