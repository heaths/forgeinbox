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
}
