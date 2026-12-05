import SwiftUI

extension View {
    /// Highlights a borderless control while the pointer is over it.
    func hoverHighlight() -> some View {
        modifier(HoverHighlight())
    }

    /// Draws the shared hover highlight behind the view while `isHighlighted` is true.
    ///
    /// For views that track hover themselves, such as ``InboxRow``.
    func hoverHighlightBackground(_ isHighlighted: Bool) -> some View {
        background {
            HoverHighlight.shape
                // A translucent system fill adapts to appearance, Increase Contrast and desktop tinting.
                .fill(.fill.tertiary)
                .opacity(isHighlighted ? 1 : 0)
        }
    }
}

/// Pads a borderless control and highlights it while the pointer is over it.
private struct HoverHighlight: ViewModifier {
    static let shape = RoundedRectangle(cornerRadius: 6)

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .padding(4)
            .hoverHighlightBackground(isHovering && isEnabled)
            .contentShape(Self.shape)
            .onHover { isHovering = $0 }
    }
}
