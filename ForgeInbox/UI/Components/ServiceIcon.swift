import SwiftUI

/// A forge service's icon.
///
/// GitHub uses its official, unmodified Invertocat (black in light mode, white in dark,
/// per GitHub's logo rules). Gitea, Forgejo and Codeberg use their unmodified, full-color logos,
/// credited in ``LogoCredits``. Tangled's logo is shown in one solid color, as its brand license
/// allows. Services that don't allow their logo (see ``ForgeKind/allowsLogo``) get an empty slot
/// of the same size, so names beside it still line up.
struct ServiceIcon: View {
    let kind: ForgeKind
    var size: CGFloat = 14

    var body: some View {
        Group {
            switch kind {
            case .github, .gitea, .forgejo, .codeberg:
                // Never tinted or rendered as a template: the logos' rules require them unmodified.
                Image(logoName)
                    .resizable()
                    .renderingMode(.original)
                    .scaledToFit()
            case .tangled:
                // Color.primary rather than .primary, which would fade inside secondary text.
                Image(logoName)
                    .resizable()
                    .renderingMode(.template)
                    .scaledToFit()
                    .foregroundStyle(Color.primary)
            case .gitlab:
                // No placeholder box or border: the slot stays empty.
                Color.clear
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(kind.displayName)
        // An empty slot has nothing to announce; the name is always written beside it.
        .accessibilityHidden(!kind.allowsLogo)
    }

    private var logoName: String {
        switch kind {
        case .github: "GitHubMark"
        case .gitea: "GiteaLogo"
        case .forgejo: "ForgejoLogo"
        case .codeberg: "CodebergLogo"
        case .tangled: "TangledLogo"
        case .gitlab: ""
        }
    }
}

#Preview {
    HStack {
        ForEach(ForgeKind.allCases, id: \.self) { ServiceIcon(kind: $0, size: 24) }
    }
    .padding()
}
