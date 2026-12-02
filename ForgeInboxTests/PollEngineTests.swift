import Foundation
import Testing
@testable import ForgeInbox

/// Scheduling decisions, driven through a real ``InboxStore`` and ``GitHubAdapter`` against a
/// stubbed GitHub, with a scheduler and clock the tests advance by hand.
@MainActor
struct PollEngineTests {
    let github = FakeGitHub()
    let scheduler = ManualScheduler()
    let conditions = TestConditions()
    let clock = TestClock()
    let defaults = UserDefaults(suiteName: "PollEngineTests-\(UUID().uuidString)")!
    let accounts = AccountStore(settings: InMemorySettingsStore(), credentials: InMemoryCredentialStore())

    init() throws {
        _ = try accounts.add(Account(kind: .github, baseURL: URL(string: "https://api.github.com")!, login: "alice", userID: "1"), token: "x")
        github.threads = [("1", "2026-12-01T10:00:00Z")]
    }

    func makeEngine() -> PollEngine {
        let inbox = InboxStore(accounts: accounts, defaults: defaults, session: github.session)
        let clock = clock
        return PollEngine(inbox: inbox, scheduler: scheduler, conditions: conditions, defaults: defaults, baseIntervalOverride: nil) { clock.now }
    }

    @Test func startPollsRightAwayAndSchedulesTheBaseInterval() async {
        let engine = makeEngine()
        await engine.start()

        #expect(github.notificationRequests == 1)
        #expect(scheduler.interval == IntervalPolicy.defaultBase)
        #expect(scheduler.isRunning)
    }

    @Test func ticksSkipAnAccountUntilTheServerPollIntervalPasses() async {
        github.headers = ["X-Poll-Interval": "120"]
        let engine = makeEngine()
        await engine.start()

        clock.advance(by: .seconds(60))
        await scheduler.fire()
        #expect(github.notificationRequests == 1)

        clock.advance(by: .seconds(60))
        await scheduler.fire()
        #expect(github.notificationRequests == 2)
    }

    @Test func refreshSkipsThePollIntervalButWaitsOutRetryAfter() async {
        github.headers = ["X-Poll-Interval": "60"]
        let engine = makeEngine()
        await engine.start()

        await engine.poll(.user)
        #expect(github.notificationRequests == 2)

        github.status = 429
        github.headers = ["Retry-After": "300"]
        await engine.poll(.user)
        #expect(github.notificationRequests == 3)

        await engine.poll(.user)
        clock.advance(by: .seconds(299))
        await scheduler.fire()
        #expect(github.notificationRequests == 3)

        clock.advance(by: .seconds(2))
        await engine.poll(.user)
        #expect(github.notificationRequests == 4)
    }

    @Test func failuresBackOffExponentially() async {
        github.status = 500
        let engine = makeEngine()
        await engine.start()
        #expect(github.notificationRequests == 1)

        // One failure: wait 60 s.
        clock.advance(by: .seconds(60))
        await scheduler.fire()
        #expect(github.notificationRequests == 2)

        // Two failures: wait 120 s.
        clock.advance(by: .seconds(60))
        await scheduler.fire()
        #expect(github.notificationRequests == 2)
        clock.advance(by: .seconds(60))
        await scheduler.fire()
        #expect(github.notificationRequests == 3)

        // A success resets the backoff.
        github.status = 200
        clock.advance(by: .seconds(240))
        await scheduler.fire()
        clock.advance(by: .seconds(60))
        await scheduler.fire()
        #expect(github.notificationRequests == 5)
    }

    @Test func conditionsRescheduleRightAway() async {
        let engine = makeEngine()
        await engine.start()

        var low = PollConditions()
        low.lowPower = true
        await engine.apply(low)
        #expect(scheduler.interval == .seconds(45 * 60))

        low.onBattery = true
        await engine.apply(low)
        #expect(scheduler.interval == .seconds(90 * 60))

        await engine.apply(PollConditions())
        #expect(scheduler.interval == .seconds(15 * 60))
        #expect(scheduler.startCount == 1)
    }

    @Test func goingOfflineStopsAndComingBackPolls() async {
        let engine = makeEngine()
        await engine.start()

        var offline = PollConditions()
        offline.offline = true
        await engine.apply(offline)
        #expect(!scheduler.isRunning)

        clock.advance(by: .seconds(600))
        await engine.poll(.inboxOpened)
        #expect(github.notificationRequests == 1)

        await engine.apply(PollConditions())
        #expect(scheduler.isRunning)
        #expect(github.notificationRequests == 2)
    }

    @Test func wakingPollsOnlyWhenDue() async {
        let engine = makeEngine()
        await engine.start()

        var asleep = PollConditions()
        asleep.asleep = true
        await engine.apply(asleep)
        #expect(!scheduler.isRunning)

        // A quick sleep: the account isn't due yet.
        await engine.apply(PollConditions())
        #expect(scheduler.isRunning)
        #expect(github.notificationRequests == 1)

        await engine.apply(asleep)
        clock.advance(by: .seconds(3600))
        await engine.apply(PollConditions())
        #expect(github.notificationRequests == 2)
    }

    @Test func changingTheBaseIntervalReschedulesRightAway() async {
        let engine = makeEngine()
        await engine.start()

        defaults.set(3600.0, forKey: PollEngine.baseIntervalKey)
        engine.baseIntervalDidChange()

        #expect(scheduler.interval == .seconds(3600))
    }

    @Test func overrideIgnoresTheSetting() async {
        defaults.set(3600.0, forKey: PollEngine.baseIntervalKey)
        let inbox = InboxStore(accounts: accounts, defaults: defaults, session: github.session)
        let clock = clock
        let engine = PollEngine(inbox: inbox, scheduler: scheduler, conditions: conditions, defaults: defaults, baseIntervalOverride: .seconds(60)) { clock.now }
        await engine.start()

        #expect(scheduler.interval == .seconds(60))
    }

    @Test(arguments: [10.0, 24 * 3600.0])
    func savedBaseIntervalsOutOfRangeAreClamped(seconds: Double) {
        defaults.set(seconds, forKey: PollEngine.baseIntervalKey)
        let base = makeEngine().baseInterval

        #expect(base >= IntervalPolicy.minimumBase)
        #expect(base <= IntervalPolicy.maximumBase)
    }

    @Test func removedAccountsStopPolling() async throws {
        let engine = makeEngine()
        await engine.start()

        try accounts.removeAll()
        clock.advance(by: .seconds(60))
        await scheduler.fire()

        #expect(github.notificationRequests == 1)
    }
}

// MARK: - Test doubles

/// A scheduler that ticks only when a test calls ``fire()``.
final class ManualScheduler: PollScheduler {
    private(set) var interval: Duration?
    private(set) var startCount = 0
    private var tick: (@MainActor @Sendable () async -> TickResult)?

    var isRunning: Bool { interval != nil }

    func start(interval: Duration, tick: @escaping @MainActor @Sendable () async -> TickResult) {
        self.interval = interval
        self.tick = tick
        startCount += 1
    }

    func reschedule(interval: Duration) {
        self.interval = interval
    }

    func stop() {
        interval = nil
    }

    /// Runs one tick, as the system would when the interval passes.
    @discardableResult
    func fire() async -> TickResult? {
        guard isRunning, let tick else { return nil }
        return await tick()
    }
}

/// Conditions that tests pass straight to ``PollEngine/apply(_:)``.
final class TestConditions: PollConditionsProvider {
    var current = PollConditions()
    var changes: AsyncStream<PollConditions> { AsyncStream { _ in } }
}

/// A clock that only moves when a test advances it.
final class TestClock {
    private(set) var now = ContinuousClock.now

    func advance(by duration: Duration) {
        now += duration
    }
}
