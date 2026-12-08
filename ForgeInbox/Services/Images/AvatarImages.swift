import CoreGraphics
import Foundation
import ImageIO

/// The size avatars are shown and loaded at.
nonisolated enum AvatarSize {
    /// The on-screen size in points.
    static let points: CGFloat = 20

    /// The largest image size to fetch and decode: the point size at 2× (Retina).
    static let pixels = 40
}

/// Loads avatars, shrunk to ``AvatarSize/pixels`` and shared by every view that shows them.
///
/// Downloads go through ``NetworkSessions/images``, whose disk cache keeps the original files.
/// Only the small decoded images stay in memory, in a cache the system can empty when memory is low.
nonisolated enum AvatarImages {
    // NSCache is thread-safe, and evicts entries on its own under memory pressure.
    private static let cache: NSCache<NSURL, CGImage> = {
        let cache = NSCache<NSURL, CGImage>()
        // About 650 avatars at 40 × 40 pixels, 4 bytes each.
        cache.totalCostLimit = 4_000_000
        return cache
    }()

    /// The image for `url` if it's already loaded.
    static func cachedImage(for url: URL) -> CGImage? {
        cache.object(forKey: url as NSURL)
    }

    /// The image for `url`, from memory if loaded, otherwise downloaded (or read from disk) and shrunk.
    ///
    /// - Returns: `nil` if the download fails or the data isn't an image.
    static func image(for url: URL) async -> CGImage? {
        if let image = cachedImage(for: url) { return image }
        guard let (data, _) = try? await NetworkSessions.images.data(from: url),
              let image = await downsample(data)
        else { return nil }
        cache.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
        return image
    }

    /// Decodes `data` straight to a small image, so the full-size image is never held in memory.
    // @concurrent runs the decoding off the main actor.
    @concurrent private static func downsample(_ data: Data) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: AvatarSize.pixels,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}
