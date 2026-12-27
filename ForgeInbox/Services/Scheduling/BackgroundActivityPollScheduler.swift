#if os(macOS)
import Foundation
import os

/// Ticks with `NSBackgroundActivityScheduler`, which may run work later than asked to coalesce
/// timers and respect App Nap.
///
/// The first tick after a reschedule can come early, even within seconds. That's harmless:
/// ``PollEngine`` skips accounts that aren't due.
final class BackgroundActivityPollScheduler: PollScheduler {
    private let identifier: String
    private var activity: NSBackgroundActivityScheduler?
    private var tick: Tick?

    /// The engine's tick, called on the main actor.
    typealias Tick = @MainActor @Sendable () async -> TickResult

    /// Creates a scheduler.
    /// - Parameter identifier: A reverse-DNS name the system uses to track this activity.
    init(identifier: String = "dev.heaths.ForgeInbox.poll") {
        self.identifier = identifier
    }

    func start(interval: Duration, tick: @escaping @MainActor @Sendable () async -> TickResult) {
        self.tick = tick
        reschedule(interval: interval)
    }

    func reschedule(interval: Duration) {
        // The explicit type keeps the unwrapped closure Sendable.
        guard let tick: Tick = self.tick else { return }
        // A scheduler's interval is fixed once it's scheduled, so replace it.
        activity?.invalidate()

        let seconds = TimeInterval(interval.components.seconds)
        let activity = NSBackgroundActivityScheduler(identifier: identifier)
        activity.repeats = true
        activity.interval = seconds
        activity.tolerance = seconds * 0.15
        activity.qualityOfService = .utility
        activity.schedule(Self.makeBlock(activity: activity, tick: tick))
        self.activity = activity

        Logger.Network.polling.debug("Scheduled polling every \(seconds, format: .fixed(precision: 0)) s")
    }

    func stop() {
        activity?.invalidate()
        activity = nil
        Logger.Network.polling.debug("Stopped scheduled polling")
    }

    /// Builds the block the system calls on a background queue.
    ///
    /// `nonisolated` so the block isn't tied to the main actor; `tick` hops there itself.
    private nonisolated static func makeBlock(
        activity: NSBackgroundActivityScheduler,
        tick: @escaping @MainActor @Sendable () async -> TickResult
    ) -> @Sendable (@escaping NSBackgroundActivityScheduler.CompletionHandler) -> Void {
        // The system only reads shouldDefer from the queue it calls the block on.
        nonisolated(unsafe) let activity = activity
        return { completion in
            if activity.shouldDefer {
                completion(.deferred)
                return
            }
            Task {
                let result = await tick()
                completion(result == .deferred ? .deferred : .finished)
            }
        }
    }
}
#endif
