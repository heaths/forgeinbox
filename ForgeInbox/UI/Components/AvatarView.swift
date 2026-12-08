import SwiftUI

/// A circular avatar, loaded small through ``AvatarImages``.
///
/// Shows a neutral circle while loading or if loading fails.
struct AvatarView: View {
    let url: URL
    var size: CGFloat = AvatarSize.points

    @State private var image: CGImage?

    var body: some View {
        Group {
            // An avatar loaded for another row shows at once, without the placeholder.
            if let image = image ?? AvatarImages.cachedImage(for: url) {
                Image(decorative: image, scale: 1)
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
            image = await AvatarImages.image(for: url)
        }
    }
}
