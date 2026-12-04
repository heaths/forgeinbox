import AppKit
import SwiftUI

/// The menu bar icon, with a dot in the user's accent color when items arrive that the list hasn't shown yet.
///
/// The accent-colored dot is a deliberate choice to draw attention. Native menu bar icons are
/// template images that macOS tints, but templates can't carry color, so the dotted icon is drawn
/// in code. The trade-off: it doesn't dim on an inactive display like other icons do.
///
/// To use the native pattern instead, add a `MenuBarIconUnread` template asset with the dot (and a
/// knockout ring) drawn in, show it in place of ``iconWithDot()``, and delete the drawing code
/// and accent color observer.
struct MenuBarLabel: View {
    /// Whether to show the dot.
    let hasNewItems: Bool

    // Changes when the user picks another accent color, so the dot is redrawn.
    @State private var colorGeneration = 0

    var body: some View {
        Group {
            if hasNewItems {
                Image(nsImage: Self.iconWithDot())
                    .id(colorGeneration)
            } else {
                // A template image, so macOS tints it for light, dark and highlighted menu bars.
                Image("MenuBarIcon")
            }
        }
        .accessibilityLabel(hasNewItems ? "Forge Inbox, new items" : "Forge Inbox")
        .onReceive(NotificationCenter.default.publisher(for: NSColor.systemColorsDidChangeNotification)) { _ in
            colorGeneration += 1
        }
    }

    // MARK: - Drawing

    /// The dot's radius in the 18 pt icon.
    private static let dotRadius: CGFloat = 2.5

    /// The width of the label-colored ring around the dot: 2 px on Retina, 1 px otherwise.
    private static let ringWidth: CGFloat = 1

    /// The dot's center, placed so the ring touches the icon's top and right edges without
    /// clipping. AppKit's y axis points up, so y is measured from the bottom. In the plan's
    /// 824-unit grid (starting at 100, 100) that's center (764, 260), ring radius 160.
    private static let dotCenter = CGPoint(x: 18 - (dotRadius + ringWidth), y: 18 - (dotRadius + ringWidth))

    /// Draws the template glyph in the menu bar's label color plus an accent-colored dot with a
    /// label-colored ring, so the dot stands out on a translucent menu bar.
    ///
    /// The menu bar drops color from template images, so this one isn't a template. The drawing
    /// handler runs each time the image is drawn, so ``NSColor/labelColor`` and
    /// ``NSColor/controlAccentColor`` resolve against the menu bar's current appearance.
    static func iconWithDot() -> NSImage {
        guard let glyph = NSImage(named: "MenuBarIcon") else { return NSImage() }

        let image = NSImage(size: glyph.size, flipped: false) { rect in
            glyph.draw(in: rect)
            // Recolor the black glyph: sourceAtop paints only where the glyph already has alpha.
            NSColor.labelColor.set()
            rect.fill(using: .sourceAtop)

            // The ring is a solid label-colored circle under the dot, the color a template would get.
            NSColor.labelColor.setFill()
            circle(radius: dotRadius + ringWidth).fill()
            NSColor.controlAccentColor.setFill()
            circle(radius: dotRadius).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func circle(radius: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: CGRect(x: dotCenter.x - radius, y: dotCenter.y - radius,
                                    width: radius * 2, height: radius * 2))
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

#Preview("No new items, enlarged") {
    // 8× so the ring and its clearance from the hammer are easy to check.
    Image("MenuBarIcon")
        .resizable()
        .frame(width: 144, height: 144)
        .padding()
}

#Preview("New items, enlarged") {
    // 8× so the ring and its clearance from the hammer are easy to check.
    Image(nsImage: MenuBarLabel.iconWithDot())
        .resizable()
        .frame(width: 144, height: 144)
        .padding()
}
