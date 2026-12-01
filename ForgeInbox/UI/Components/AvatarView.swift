import AppKit
import SwiftUI

/// A circular avatar loaded through the image session's disk cache.
///
/// Shows a neutral circle while loading or if loading fails.
struct AvatarView: View {
    let url: URL
    var size: CGFloat = 20

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Circle().fill(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        // A ring in the background color separates overlapping avatars.
        .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
        .accessibilityHidden(true)
        // .task(id:) cancels and restarts the load if the row is reused for another URL.
        .task(id: url) {
            image = await Self.load(url)
        }
    }

    /// Loads an image. URLSession downloads it off the main actor; `NSImage` is created on it.
    private static func load(_ url: URL) async -> NSImage? {
        guard let (data, _) = try? await NetworkSessions.images.data(from: url) else { return nil }
        return NSImage(data: data)
    }
}
