import SwiftUI

/// Credits for the service logos whose licenses require attribution.
///
/// Gitea's and Forgejo's logos are CC BY-SA 4.0. Codeberg's is CC0 and needs no credit, only
/// its trademark notice, which Add Account shows. GitHub's Invertocat is used under GitHub's
/// logo rules, and Tangled's logo under its brand license; neither asks for credit.
struct LogoCredits: View {
    /// The services to credit; defaults to all that need it.
    var kinds: [ForgeKind] = [.gitea, .forgejo]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(kinds, id: \.self) { kind in
                switch kind {
                case .gitea:
                    Text("[Gitea logo](https://gitea.com/gitea/design) by The Gitea Authors, licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).")
                case .forgejo:
                    Text("[Forgejo logo](https://codeberg.org/forgejo/governance/src/branch/main/branding) by Caesar Schinas, licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).")
                default:
                    EmptyView()
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview {
    LogoCredits()
        .padding()
        .frame(width: 400)
}
