import Foundation

/// What this Mac keeps in Spotlight.
///
/// Kept in `UserDefaults` rather than synced with the accounts: each Mac has its own index, so
/// showing private items on one shouldn't show them on another.
nonisolated struct SpotlightSettings: @unchecked Sendable {
    // Unchecked because UserDefaults is thread-safe but not marked Sendable.
    let defaults: UserDefaults

    /// The key for whether inbox items show in Spotlight.
    static let isEnabledKey = "spotlightEnabled"

    /// The key for whether items in private repositories do too, for every account.
    static let includesPrivateKey = "spotlightIncludesPrivate"

    /// The key for how many days read items stay, or 0 to remove them right away.
    static let readItemDaysKey = "spotlightReadItemDays"

    /// The default for ``readItemDaysKey``: a month, like Spotlight's own.
    static let defaultReadItemDays = 30

    /// The key for whether one account's private items show even if other accounts' don't.
    static func includesPrivateKey(for id: Account.ID) -> String {
        "\(includesPrivateKey).\(id.uuidString)"
    }

    var isEnabled: Bool { defaults.object(forKey: Self.isEnabledKey) as? Bool ?? true }

    /// How long read items stay, in seconds.
    var readItemLifetime: TimeInterval {
        let days = defaults.object(forKey: Self.readItemDaysKey) as? Int ?? Self.defaultReadItemDays
        return TimeInterval(days) * 86_400
    }

    /// Whether everything in the account can be shown, private or not.
    func includesPrivate(for id: Account.ID) -> Bool {
        defaults.bool(forKey: Self.includesPrivateKey) || defaults.bool(forKey: Self.includesPrivateKey(for: id))
    }

    /// Whether an item can be shown. Everything on a self-hosted server counts as private, since
    /// a repository public there may still be limited to one company.
    func allows(isPrivate: Bool, in account: Account) -> Bool {
        isEnabled && (includesPrivate(for: account.id) || !(isPrivate || account.isSelfHosted))
    }

    /// Whether ``allows(isPrivate:in:)`` depends on which of the account's items are private.
    func needsVisibility(for account: Account) -> Bool {
        allows(isPrivate: false, in: account) && !allows(isPrivate: true, in: account)
    }
}
