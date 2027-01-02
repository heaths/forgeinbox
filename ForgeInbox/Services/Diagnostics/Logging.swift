import Foundation
import os

// Logs never include logins, hosts, tokens, repository names or item titles. Accounts are
// identified by `Account.id`, a random UUID that persists and syncs with the account list, so
// it's logged as public; item and thread IDs are logged as private hashes.

extension Logger {
    /// Subsystem names, so Console and `log stream --predicate` can filter by area.
    private nonisolated enum Subsystem {
        static let ui = "dev.heaths.ForgeInbox.UI"
        static let network = "dev.heaths.ForgeInbox.Network"
        static let storage = "dev.heaths.ForgeInbox.Storage"
    }

    /// User actions in the UI, logged at `info` so they're kept only when requested.
    nonisolated enum UI {
        /// Signing in, signing in again and removing accounts.
        static let auth = Logger(subsystem: Subsystem.ui, category: "Auth")
        /// Refreshes the user asked for.
        static let polling = Logger(subsystem: Subsystem.ui, category: "Polling")
        /// Opening items and marking them read.
        static let read = Logger(subsystem: Subsystem.ui, category: "Read")
    }

    /// Calls the app makes to forges and the decisions that drive them.
    nonisolated enum Network {
        /// Device-flow sign-in, token checks and token refreshes.
        static let auth = Logger(subsystem: Subsystem.network, category: "Auth")
        /// Scheduling and polling decisions, logged at `debug`.
        static let polling = Logger(subsystem: Subsystem.network, category: "Polling")
        /// Fetching items and marking them read.
        static let read = Logger(subsystem: Subsystem.network, category: "Read")
    }

    /// Settings and accounts kept on this Mac or synced through iCloud.
    nonisolated enum Storage {
        /// iCloud key-value store changes and problems.
        static let sync = Logger(subsystem: Subsystem.storage, category: "Sync")
        /// Items kept in Spotlight.
        static let spotlight = Logger(subsystem: Subsystem.storage, category: "Spotlight")
    }
}

extension OSSignposter {
    /// Signposts for authentication calls, shown in Instruments' os_signpost track.
    nonisolated static let auth = OSSignposter(logger: Logger.Network.auth)

    /// Signposts for polls, which group the fetches they start.
    nonisolated static let polling = OSSignposter(logger: Logger.Network.polling)

    /// Signposts for fetching and marking items read.
    nonisolated static let read = OSSignposter(logger: Logger.Network.read)

    /// Runs `operation` inside a signpost interval tagged with the account it's for.
    ///
    /// The interval ends with `outcome`'s past-tense description of the result, such as
    /// "Marked read", or with "failed" when `operation` throws.
    /// - Parameter outcome: Describes the result; a constant label, since it's logged as public.
    func withInterval<T>(
        _ name: StaticString,
        account: UUID?,
        isolation: isolated (any Actor)? = #isolation,
        outcome: (T) -> String,
        _ operation: () async throws -> T
    ) async throws -> T {
        let state = beginInterval(name, id: makeSignpostID(), "account: \(account?.uuidString ?? "new", privacy: .public)")
        do {
            let result = try await operation()
            // OSLogMessage arguments are escaping autoclosures, so evaluate the non-escaping closure first.
            let description = outcome(result)
            endInterval(name, state, "\(description, privacy: .public)")
            return result
        } catch {
            endInterval(name, state, "failed: \(error.logDescription, privacy: .public)")
            throw error
        }
    }
}

extension Error {
    /// The error's domain and code, which identify it without the user data its message may hold.
    ///
    /// Swift errors bridge to their type name and case index, e.g. "GitHubKit.GitHubError 3".
    nonisolated var logDescription: String {
        if self is CancellationError { return "cancelled" }
        let error = self as NSError
        return "\(error.domain) \(error.code)"
    }
}
