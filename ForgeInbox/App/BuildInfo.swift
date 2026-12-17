import Foundation

/// The app's version and where it was built from, read from its Info.plist.
nonisolated struct BuildInfo: Sendable {
    /// The marketing version, such as "0.2.0".
    let version: String
    /// The first 8 characters of the commit the app was built from, or `nil` for local builds.
    let commit: String?
    /// When the app was built.
    let buildDate: Date?

    /// The running app's build information.
    static let main = BuildInfo(bundle: .main)

    /// Reads build information from a bundle's Info.plist.
    ///
    /// Release builds set `ForgeInboxCommit` and `ForgeInboxBuildDate` from build settings;
    /// local builds leave them empty, so the build date falls back to the executable's.
    init(bundle: Bundle) {
        let info = bundle.infoDictionary ?? [:]
        version = info["CFBundleShortVersionString"] as? String ?? "0.0.0"
        commit = (info["ForgeInboxCommit"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(8)) }
        buildDate = (info["ForgeInboxBuildDate"] as? String).flatMap { try? Date($0, strategy: .iso8601) }
            ?? (try? bundle.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// Creates build information with known values, for previews and tests.
    init(version: String, commit: String?, buildDate: Date?) {
        self.version = version
        self.commit = commit
        self.buildDate = buildDate
    }

    /// "Version 0.2.0 (e8f54c3a)", or "Version 0.2.0" when the commit isn't known.
    var versionDescription: String {
        if let commit {
            String(localized: "Version \(version) (\(commit))", comment: "App version and commit, e.g. \"Version 0.2.0 (e8f54c3a)\".")
        } else {
            String(localized: "Version \(version)", comment: "App version, e.g. \"Version 0.2.0\".")
        }
    }
}
