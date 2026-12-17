import SwiftUI

/// The menu bar icon: an anvil, with sparks rising from it when items arrive that the list hasn't
/// shown yet.
///
/// Both states are template images on the same canvas, so macOS tints them for light, dark,
/// highlighted and inactive menu bars and the anvil doesn't move when the sparks appear.
struct MenuBarLabel: View {
    /// Whether to show the sparks.
    let hasNewItems: Bool

    var body: some View {
        Image(hasNewItems ? "MenuBarIconUnread" : "MenuBarIcon")
            .accessibilityLabel(hasNewItems ? "Forge Inbox, new items" : "Forge Inbox")
    }
}

#Preview("No new items") {
    MenuBarLabel(hasNewItems: false)
        .padding()
}

#Preview("New items") {
    MenuBarLabel(hasNewItems: true)
        .padding()
}

#Preview("Enlarged") {
    // 8× so the spacing between the sparks and the anvil is easy to check.
    HStack {
        Image("MenuBarIcon")
            .resizable()
            .frame(width: 144, height: 144)
        Image("MenuBarIconUnread")
            .resizable()
            .frame(width: 144, height: 144)
    }
    .padding()
}
