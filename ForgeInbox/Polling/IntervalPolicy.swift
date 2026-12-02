import Foundation

/// Turns the user's base interval, platform conditions and server signals into wait times.
///
/// The multipliers are starting points to tune. Server signals can only make a wait longer.
nonisolated enum IntervalPolicy {
    /// The shortest base interval; matches ``defaultServerFloor``.
    static let minimumBase: Duration = .seconds(60)

    /// The longest base interval, and the longest conditions can stretch any interval to.
    static let maximumBase: Duration = .seconds(6 * 60 * 60)

    /// The base intervals General settings offers, shortest first.
    static let baseChoices: [Duration] = [
        .seconds(60), .seconds(5 * 60), .seconds(15 * 60), .seconds(30 * 60),
        .seconds(60 * 60), .seconds(2 * 60 * 60), .seconds(4 * 60 * 60), .seconds(6 * 60 * 60),
    ].filter { (minimumBase...maximumBase).contains($0) }

    /// The base interval used until the user picks one.
    static let defaultBase: Duration = .seconds(15 * 60)

    /// The shortest wait between scheduled polls of one account when the server doesn't say.
    static let defaultServerFloor: Duration = .seconds(60)

    /// The longest exponential backoff after failures; a server's `Retry-After` can still be longer.
    static let maximumBackoff: Duration = .seconds(30 * 60)

    /// Keeps a saved base interval within ``minimumBase`` and ``maximumBase``, such as one from an older version.
    static func clampedBase(_ base: Duration) -> Duration {
        min(max(base, minimumBase), maximumBase)
    }

    /// The choice in ``baseChoices`` closest to `base`, so a saved value that isn't offered still shows one.
    static func nearestChoice(to base: Duration) -> Duration {
        baseChoices.min { abs(($0 - base) / .seconds(1)) < abs(($1 - base) / .seconds(1)) } ?? defaultBase
    }

    /// How often the scheduler should tick, or `nil` to stop while offline or asleep.
    static func schedulerInterval(base: Duration, conditions: PollConditions) -> Duration? {
        guard !conditions.isPaused else { return nil }

        var multiplier = 1.0
        if conditions.lowPower { multiplier *= 3 }
        if conditions.onBattery { multiplier *= 2 }
        if conditions.constrained { multiplier *= 2 }
        if conditions.userIdle { multiplier *= 4 }
        let thermal: Double = switch conditions.thermal {
        case .serious: 2
        case .critical: 4
        default: 1
        }
        multiplier *= thermal

        return min(base * multiplier, max(base, maximumBase))
    }

    /// The shortest wait before an account's next scheduled poll after a successful one.
    /// - Parameter serverFloor: The server's requested minimum, such as GitHub's `X-Poll-Interval`.
    static func waitAfterSuccess(serverFloor: Duration?) -> Duration {
        max(serverFloor ?? defaultServerFloor, .zero)
    }

    /// The wait after `failures` failures in a row: exponential backoff, or longer if the server asked.
    /// - Parameter retryAfter: The server's `Retry-After` or rate-limit reset wait, if any.
    static func waitAfterFailure(failures: Int, retryAfter: Duration?) -> Duration {
        let exponent = min(max(failures - 1, 0), 10)
        let backoff = min(defaultServerFloor * (1 << exponent), maximumBackoff)
        return max(backoff, retryAfter ?? .zero)
    }
}
