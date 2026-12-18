import SwiftUI

#if os(macOS)
import AppKit

extension View {
    /// Makes the app active and brings the view's window to the front each time it appears.
    ///
    /// A menu bar app isn't frontmost, and since macOS 14 activation is only a request, which
    /// the system may refuse or apply before a new window exists. Ordering the window front
    /// once it's on screen keeps it from opening behind the active app (often Xcode).
    func bringToFront() -> some View {
        modifier(BringToFront())
    }
}

private struct BringToFront: ViewModifier {
    @State private var anchor = WindowAnchor()

    func body(content: Content) -> some View {
        content
            .background(WindowReader(anchor: anchor))
            .onAppear {
                // Wait a turn so the window is attached and shown before ordering it front.
                DispatchQueue.main.async {
                    NSApplication.shared.activate()
                    anchor.window?.makeKeyAndOrderFront(nil)
                }
            }
    }
}

/// Holds a weak reference to the window hosting a view.
private final class WindowAnchor {
    weak var window: NSWindow?
}

/// Records the hosting window in a ``WindowAnchor`` once the view is in one.
private struct WindowReader: NSViewRepresentable {
    let anchor: WindowAnchor

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.anchor = anchor
        return view
    }

    func updateNSView(_ nsView: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var anchor: WindowAnchor?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { anchor?.window = window }
        }
    }
}
#else
extension View {
    /// Does nothing where windows aren't ordered by the app.
    func bringToFront() -> some View { self }
}
#endif
