import SwiftUI

/// An item's kind icon, colored by its state as described in the plan's Branding section.
struct StateIconView: View {
    let kind: ItemKind
    let state: ItemState
    var size: CGFloat = 24

    var body: some View {
        image
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(color)
            .accessibilityLabel([state.adjective, kind.singularName].compactMap { $0 }.joined(separator: " ").capitalizedFirst)
    }

    private var image: Image {
        switch kind {
        case .issue: Image("IssueIcon")
        case .pullRequest: Image("PullRequestIcon")
        case .discussion: Image("DiscussionIcon")
        case .commit: Image(systemName: "smallcircle.filled.circle")
        case .release: Image(systemName: "tag")
        case .other: Image(systemName: "bell")
        }
    }

    /// System colors adapt to light and dark mode and to Increase Contrast.
    private var color: Color {
        switch (kind, state) {
        case (_, .open): Color(nsColor: .systemGreen)
        case (_, .completed), (_, .merged), (_, .answered): Color(nsColor: .systemPurple)
        // A closed pull request wasn't merged (red); a closed issue had no "completed" reason (gray).
        case (.pullRequest, .closed): Color(nsColor: .systemRed)
        case (_, .closed): Color(nsColor: .systemGray)
        case (_, .unknown): .secondary
        }
    }
}

private extension String {
    /// Uppercases only the first character, so "pull request" stays lowercase after it.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

#Preview {
    VStack(alignment: .leading) {
        HStack { StateIconView(kind: .issue, state: .open); StateIconView(kind: .issue, state: .completed); StateIconView(kind: .issue, state: .closed) }
        HStack { StateIconView(kind: .pullRequest, state: .open); StateIconView(kind: .pullRequest, state: .merged); StateIconView(kind: .pullRequest, state: .closed) }
        HStack { StateIconView(kind: .discussion, state: .open); StateIconView(kind: .discussion, state: .answered); StateIconView(kind: .commit, state: .unknown) }
    }
    .padding()
}
