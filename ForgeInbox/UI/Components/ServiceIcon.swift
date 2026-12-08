import SwiftUI

/// A forge service's icon.
///
/// GitHub uses its official, unmodified Invertocat (black in light mode, white in dark,
/// per GitHub's logo rules). Services that don't allow their logo (see ``ForgeKind/allowsLogo``)
/// get an empty slot of the same size, so names beside it still line up. Other services show
/// a neutral letter badge until their logos are added; see the plan's Branding section.
struct ServiceIcon: View {
    let kind: ForgeKind
    var size: CGFloat = 14

    var body: some View {
        Group {
            switch kind {
            case .github:
                Image("GitHubMark")
                    .resizable()
                    .scaledToFit()
            case _ where !kind.allowsLogo:
                // No placeholder box or border: the slot stays empty.
                Color.clear
            default:
                Text(verbatim: String(kind.displayName.prefix(1)))
                    .font(.system(size: size * 0.6, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
                    .overlay(RoundedRectangle(cornerRadius: size * 0.25).strokeBorder(.secondary, lineWidth: 1))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(kind.displayName)
        // An empty slot has nothing to announce; the name is always written beside it.
        .accessibilityHidden(!kind.allowsLogo)
    }
}

#Preview {
    HStack {
        ForEach(ForgeKind.allCases, id: \.self) { ServiceIcon(kind: $0, size: 24) }
    }
    .padding()
}
