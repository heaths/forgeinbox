import Foundation

/// Shared URL sessions.
nonisolated enum NetworkSessions {
    /// For forge API calls.
    ///
    /// The URL cache is off so a `304 Not Modified` reaches the adapter instead of being
    /// swapped for a cached `200`, and so private API responses never land on disk.
    static let api: URLSession = {
        // Ephemeral also keeps cookies and credentials in memory only.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    /// For avatars and other images, with a disk cache that revalidates automatically.
    static let images: URLSession = {
        let configuration = URLSessionConfiguration.default
        let directory = URL.cachesDirectory.appending(path: "Images", directoryHint: .isDirectory)
        // Little memory: views keep decoded images (see AvatarImages), so the downloaded files are
        // only read again when one is dropped. Disk keeps them across launches.
        configuration.urlCache = URLCache(memoryCapacity: 2_000_000, diskCapacity: 50_000_000, directory: directory)
        return URLSession(configuration: configuration)
    }()
}
