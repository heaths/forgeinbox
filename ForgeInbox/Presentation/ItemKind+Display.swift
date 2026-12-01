import Foundation

extension ItemKind {
    /// The singular name, as in "Open issue".
    nonisolated var singularName: String {
        switch self {
        case .issue: "issue"
        case .pullRequest: "pull request"
        case .discussion: "discussion"
        case .commit: "commit"
        case .release: "release"
        case .other: "item"
        }
    }

    /// The plural title, for group headers and the filter menu.
    nonisolated var pluralTitle: String {
        switch self {
        case .issue: "Issues"
        case .pullRequest: "Pull Requests"
        case .discussion: "Discussions"
        case .commit: "Commits"
        case .release: "Releases"
        case .other: "Other"
        }
    }
}

extension ItemState {
    /// The adjective for accessibility labels, or `nil` when unknown.
    nonisolated var adjective: String? {
        switch self {
        case .open: "Open"
        case .completed: "Completed"
        case .merged: "Merged"
        case .answered: "Answered"
        case .closed: "Closed"
        case .unknown: nil
        }
    }
}
