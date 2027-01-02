import Foundation
import Observation
import os

/// Decides when each account refreshes: on scheduler ticks, on wake, on reconnecting and on request.
///
/// The scheduler is only a tick source. The engine keeps a next-allowed time per account and
/// skips accounts that aren't due, so a forge's limits never depend on which scheduler fired.
@Observable
final class PollEngine {
    /// The `UserDefaults` key for the base poll interval, in seconds.
    static let baseIntervalKey = "pollInterval"

    /// The current platform conditions.
    private(set) var conditions: PollConditions

    /// How often the scheduler ticks, or `nil` while it's stopped.
    private(set) var schedulerInterval: Duration?

    @ObservationIgnored private let inbox: InboxStore
    @ObservationIgnored private let scheduler: any PollScheduler
    @ObservationIgnored private let conditionsProvider: any PollConditionsProvider
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> ContinuousClock.Instant
    @ObservationIgnored private let baseIntervalOverride: Duration?
    @ObservationIgnored private var schedules: [Account.ID: AccountSchedule] = [:]
    @ObservationIgnored private var conditionsTask: Task<Void, Never>?

    /// Creates an engine. Call ``start()`` to begin polling.
    /// - Parameters:
    ///   - defaults: Where ``baseIntervalKey`` is read.
    ///   - baseIntervalOverride: A base interval that replaces the user's setting, such as in debug builds.
    ///   - now: The current time; tests pass a clock they advance by hand.
    init(
        inbox: InboxStore,
        scheduler: any PollScheduler,
        conditions: any PollConditionsProvider,
        defaults: UserDefaults = .standard,
        baseIntervalOverride: Duration? = AppConfiguration.baseIntervalOverride,
        now: @escaping () -> ContinuousClock.Instant = { .now }
    ) {
        self.inbox = inbox
        self.scheduler = scheduler
        self.conditionsProvider = conditions
        self.defaults = defaults
        self.now = now
        self.baseIntervalOverride = baseIntervalOverride
        self.conditions = conditions.current
    }

    /// The base interval: the user's choice from General settings, unless overridden.
    var baseInterval: Duration {
        if let baseIntervalOverride { return baseIntervalOverride }
        let seconds = defaults.double(forKey: Self.baseIntervalKey)
        return seconds > 0 ? IntervalPolicy.clampedBase(.seconds(seconds)) : IntervalPolicy.defaultBase
    }

    // MARK: - Lifecycle

    /// Starts the scheduler, follows condition changes and polls right away. Later calls do nothing.
    func start() async {
        guard conditionsTask == nil else { return }

        let changes = conditionsProvider.changes
        conditionsTask = Task { [weak self] in
            for await conditions in changes {
                await self?.apply(conditions)
            }
        }

        conditions = conditionsProvider.current
        updateSchedule()
        await poll(.launch)
    }

    /// Stops the scheduler and stops following condition changes.
    func stop() {
        conditionsTask?.cancel()
        conditionsTask = nil
        scheduler.stop()
        schedulerInterval = nil
    }

    /// Applies a change to the base interval in settings right away.
    func baseIntervalDidChange() {
        updateSchedule()
    }

    /// Reschedules for new conditions, and polls when the Mac wakes or the network returns.
    func apply(_ newConditions: PollConditions) async {
        let old = conditions
        conditions = newConditions
        updateSchedule()

        if old.asleep && !newConditions.asleep {
            await poll(.wake)
        } else if old.offline && !newConditions.offline {
            await poll(.online)
        }
    }

    /// Starts, reschedules or stops the scheduler to match the base interval and conditions.
    private func updateSchedule() {
        let interval = IntervalPolicy.schedulerInterval(base: baseInterval, conditions: conditions)
        guard interval != schedulerInterval else { return }

        switch (schedulerInterval, interval) {
        case (_, nil):
            scheduler.stop()
        case (nil, let interval?):
            scheduler.start(interval: interval) { [weak self] in
                await self?.tick() ?? .finished
            }
        case (_?, let interval?):
            scheduler.reschedule(interval: interval)
        }
        schedulerInterval = interval
    }

    // MARK: - Polling

    /// Handles one scheduler tick.
    func tick() async -> TickResult {
        await poll(.scheduled)
        return .finished
    }

    /// Polls an account right away after the user signs in again or enters a new token.
    ///
    /// Drops the account's failure backoff, which the old token caused.
    func credentialsChanged(for id: Account.ID) async {
        inbox.credentialsChanged(for: id)
        schedules[id] = nil
        await poll(.accountsChanged)
    }

    /// Refreshes every account that's due for `trigger`.
    ///
    /// Only ``PollTrigger/user`` skips the wait between scheduled polls, and polls while offline;
    /// every trigger waits out a server's `Retry-After` or rate-limit reset.
    func poll(_ trigger: PollTrigger) async {
        if conditions.isPaused && trigger != .user {
            Logger.Network.polling.debug("Skipped \(trigger.rawValue, privacy: .public) poll: paused")
            return
        }

        let start = now()
        let accountIDs = inbox.pollableAccountIDs
        schedules = schedules.filter { accountIDs.contains($0.key) }

        let due = accountIDs.filter { schedules[$0, default: .init()].isDue(at: start, for: trigger) }
        Logger.Network.polling.debug("\(trigger.rawValue, privacy: .public) poll: \(due.count) of \(accountIDs.count) accounts due")
        guard !due.isEmpty else { return }

        let signpost = OSSignposter.polling.beginInterval("Poll", id: OSSignposter.polling.makeSignpostID(),
                                                          "trigger: \(trigger.rawValue, privacy: .public), accounts: \(due.count)")
        let outcomes = await inbox.refresh(only: due)
        let failures = outcomes.values.count { if case .failure = $0 { true } else { false } }
        // The store returns no outcomes when another refresh is already running.
        let result = outcomes.isEmpty ? "Skipped: already refreshing" : "Polled \(outcomes.count) accounts, \(failures) failed"
        OSSignposter.polling.endInterval("Poll", signpost, "\(result, privacy: .public)")

        for (id, outcome) in outcomes {
            schedules[id, default: .init()].record(outcome, at: start)
            Logger.Network.polling.debug("Account \(id, privacy: .public): \(String(describing: outcome), privacy: .public), \(self.schedules[id]?.failures ?? 0) failures in a row")
        }
    }
}

// MARK: - Supporting types

/// Why a poll was requested.
nonisolated enum PollTrigger: String, Sendable {
    /// The app launched.
    case launch

    /// The scheduler ticked.
    case scheduled

    /// The user chose Refresh.
    case user

    /// The inbox opened.
    case inboxOpened

    /// An account was added or removed.
    case accountsChanged

    /// The Mac woke from sleep.
    case wake

    /// The network came back.
    case online
}

/// When one account may poll next.
private nonisolated struct AccountSchedule {
    /// Before this, only ``PollTrigger/user`` polls: the server's poll interval or failure backoff.
    var notBefore: ContinuousClock.Instant?

    /// Before this, nothing polls: the server's `Retry-After` or rate-limit reset.
    var blockedUntil: ContinuousClock.Instant?

    /// Failures in a row, for exponential backoff.
    var failures = 0

    // Schedulers fire close to, not exactly at, the interval; this keeps a tick that lands a
    // moment early from skipping an account for a whole interval.
    private static let grace: Duration = .seconds(2)

    func isDue(at now: ContinuousClock.Instant, for trigger: PollTrigger) -> Bool {
        if let blockedUntil, now < blockedUntil {
            return false
        }
        if trigger != .user, let notBefore, now + Self.grace < notBefore {
            return false
        }
        return true
    }

    /// Updates the wait after a poll that started at `start`.
    mutating func record(_ outcome: RefreshOutcome, at start: ContinuousClock.Instant) {
        switch outcome {
        case .success(let nextPollAfter):
            failures = 0
            notBefore = start + IntervalPolicy.waitAfterSuccess(serverFloor: nextPollAfter)
            blockedUntil = nil
        case .failure(let retryAfter):
            failures += 1
            notBefore = start + IntervalPolicy.waitAfterFailure(failures: failures, retryAfter: retryAfter)
            blockedUntil = retryAfter.map { start + $0 }
        }
    }
}

// MARK: - Previews

extension PollEngine {
    /// An engine that never ticks and sees default conditions, for SwiftUI previews.
    static func preview(inbox: InboxStore) -> PollEngine {
        PollEngine(inbox: inbox, scheduler: IdleScheduler(), conditions: FixedConditions())
    }

    private final class IdleScheduler: PollScheduler {
        func start(interval: Duration, tick: @escaping @MainActor @Sendable () async -> TickResult) {}
        func reschedule(interval: Duration) {}
        func stop() {}
    }

    private final class FixedConditions: PollConditionsProvider {
        let current = PollConditions()
        var changes: AsyncStream<PollConditions> { AsyncStream { _ in } }
    }
}
