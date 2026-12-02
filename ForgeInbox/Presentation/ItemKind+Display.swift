import Foundation

extension ItemKind {
    /// The lowercase singular name, as in "Open issue".
    nonisolated var singularName: String {
        switch self {
        case .issue: String(localized: "issue", comment: "Item kind, lowercase singular, as in \"Open issue\".")
        case .pullRequest: String(localized: "pull request", comment: "Item kind, lowercase singular, as in \"Open pull request\".")
        case .discussion: String(localized: "discussion", comment: "Item kind, lowercase singular, as in \"Open discussion\".")
        case .commit: String(localized: "commit", comment: "Item kind, lowercase singular, as in \"Open commit\".")
        case .release: String(localized: "release", comment: "Item kind, lowercase singular, as in \"Open release\".")
        case .other: String(localized: "item", comment: "Item kind, lowercase singular, as in \"Open item\".")
        }
    }

    /// The plural title, for group headers and the filter menu.
    nonisolated var pluralTitle: String {
        switch self {
        case .issue: String(localized: "Issues")
        case .pullRequest: String(localized: "Pull Requests")
        case .discussion: String(localized: "Discussions")
        case .commit: String(localized: "Commits")
        case .release: String(localized: "Releases")
        case .other: String(localized: "Other", comment: "Group header and filter for items that aren't issues, pull requests, discussions, commits or releases.")
        }
    }
}

extension ItemState {
    /// The accessibility label for an item of `kind` in this state, such as "Open pull request".
    nonisolated func label(for kind: ItemKind) -> String {
        let name = kind.singularName
        return switch self {
        case .open: String(localized: "Open \(name)", comment: "State icon label; the argument is a lowercase item kind, e.g. \"Open pull request\".")
        case .completed: String(localized: "Completed \(name)", comment: "State icon label; the argument is a lowercase item kind, e.g. \"Completed issue\".")
        case .merged: String(localized: "Merged \(name)", comment: "State icon label; the argument is a lowercase item kind, e.g. \"Merged pull request\".")
        case .answered: String(localized: "Answered \(name)", comment: "State icon label; the argument is a lowercase item kind, e.g. \"Answered discussion\".")
        case .closed: String(localized: "Closed \(name)", comment: "State icon label; the argument is a lowercase item kind, e.g. \"Closed issue\".")
        // Uppercase only the first character, so "pull request" becomes "Pull request".
        case .unknown: name.prefix(1).uppercased() + name.dropFirst()
        }
    }
}
