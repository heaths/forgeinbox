import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Opens web pages in the user's default browser, where they're already signed in to forges.
enum ExternalBrowser {
    static func open(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}
