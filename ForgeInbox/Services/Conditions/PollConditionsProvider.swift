import Foundation

/// Platform signals that change how often to poll, combined into one value.
protocol PollConditionsProvider: AnyObject {
    /// The conditions now.
    var current: PollConditions { get }

    /// Each new value of ``current`` when it changes. Meant for a single consumer.
    var changes: AsyncStream<PollConditions> { get }
}

/// Power, network and activity state that ``IntervalPolicy`` turns into a poll interval.
nonisolated struct PollConditions: Equatable, Sendable {
    /// Low Power Mode is on.
    var lowPower = false

    /// Running on battery rather than AC power.
    var onBattery = false

    /// The system reports thermal pressure.
    var thermal: ProcessInfo.ThermalState = .nominal

    /// No network path is available.
    var offline = false

    /// The network is expensive (such as a hotspot) or in Low Data Mode.
    var constrained = false

    /// The displays are asleep or the user switched to another login session.
    var userIdle = false

    /// The Mac is going to sleep.
    var asleep = false

    /// Whether polling should stop entirely: there's no network, or the Mac is sleeping.
    var isPaused: Bool { offline || asleep }
}
