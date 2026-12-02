import Foundation

/// A platform tick source that asks the poll engine to run about every `interval`.
///
/// Implementations are the only code that creates timers. The engine decides which accounts
/// are due on each tick, so a scheduler that fires late or early never breaks a forge's limits.
protocol PollScheduler: AnyObject {
    /// Starts calling `tick` about every `interval`, replacing any earlier schedule.
    ///
    /// The next tick waits for the previous one to return.
    func start(interval: Duration, tick: @escaping @MainActor @Sendable () async -> TickResult)

    /// Changes the interval of a running schedule, starting the wait over.
    func reschedule(interval: Duration)

    /// Stops ticking until ``start(interval:tick:)`` is called again.
    func stop()
}

/// What a tick did, so the system can reschedule work it asked to defer.
nonisolated enum TickResult: Sendable {
    /// The tick polled (or had nothing due).
    case finished

    /// The system asked the app to wait; it will try again soon.
    case deferred
}
