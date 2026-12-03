import AppKit
import SwiftUI

extension View {
    /// Shows ``AppMenuItems`` when the menu bar icon is right-clicked or Control-clicked.
    ///
    /// Apply it to the `MenuBarExtra` label. A left click still opens the menu bar window.
    func statusItemMenu() -> some View {
        modifier(StatusItemMenuModifier())
    }
}

private struct StatusItemMenuModifier: ViewModifier {
    @Environment(LaunchAtLogin.self) private var launchAtLogin
    @Environment(\.openSettings) private var openSettings

    @State private var controller = StatusItemMenuController()

    func body(content: Content) -> some View {
        content
            .onAppear {
                let openSettings = openSettings
                let menu = NSHostingMenu(rootView: AppMenuItems {
                    // A menu bar app isn't frontmost, so bring it forward with its window.
                    NSApplication.shared.activate()
                    openSettings()
                }
                .environment(launchAtLogin))
                controller.install(menu)
            }
            .onDisappear { controller.uninstall() }
    }
}

/// Watches for secondary clicks on the app's status item and pops up a menu instead.
///
/// `MenuBarExtra` doesn't expose its `NSStatusItem`, so this recognizes clicks by the
/// ``NSStatusBarButton`` in the event's window.
@MainActor
private final class StatusItemMenuController {
    private var monitor: Any?

    /// Starts showing `menu` on secondary clicks, replacing any earlier menu.
    func install(_ menu: NSMenu) {
        uninstall()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
            let isSecondaryClick = event.type == .rightMouseDown
                || event.modifierFlags.contains(.control)
            guard isSecondaryClick,
                  let contentView = event.window?.contentView,
                  let button = Self.statusBarButton(in: contentView)
            else { return event }

            button.highlight(true)
            // A flipped view's y axis points down, so its bottom edge is maxY.
            let y = button.isFlipped ? button.bounds.maxY + 6 : -6
            // Blocks while the menu tracks, so the highlight lasts until it closes.
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: button)
            button.highlight(false)
            // Swallow the click so the menu bar window doesn't open too.
            return nil
        }
    }

    /// Stops watching for clicks.
    func uninstall() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    private static func statusBarButton(in view: NSView) -> NSStatusBarButton? {
        if let button = view as? NSStatusBarButton { return button }
        return view.subviews.lazy.compactMap { statusBarButton(in: $0) }.first
    }
}
