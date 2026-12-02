import Foundation
import Testing
@testable import ForgeInbox

struct IntervalPolicyTests {
    @Test func nominalConditionsUseTheBase() {
        #expect(IntervalPolicy.schedulerInterval(base: .seconds(3600), conditions: PollConditions()) == .seconds(3600))
    }

    @Test func conditionsMultiply() {
        var conditions = PollConditions()
        conditions.lowPower = true
        conditions.thermal = .serious
        #expect(IntervalPolicy.schedulerInterval(base: .seconds(1800), conditions: conditions) == .seconds(10800))
    }

    @Test func conditionsAreCappedAtTheMaximumBase() {
        var conditions = PollConditions()
        conditions.userIdle = true
        conditions.onBattery = true
        conditions.lowPower = true
        conditions.thermal = .critical
        #expect(IntervalPolicy.schedulerInterval(base: .seconds(1800), conditions: conditions) == IntervalPolicy.maximumBase)
        #expect(IntervalPolicy.schedulerInterval(base: IntervalPolicy.maximumBase, conditions: conditions) == IntervalPolicy.maximumBase)
    }

    @Test func defaultIsOffered() {
        #expect(IntervalPolicy.baseChoices.contains(IntervalPolicy.defaultBase))
        #expect(IntervalPolicy.baseChoices.first == IntervalPolicy.minimumBase)
        #expect(IntervalPolicy.baseChoices.last == IntervalPolicy.maximumBase)
    }

    @Test func unofferedValuesShowTheNearestChoice() {
        #expect(IntervalPolicy.nearestChoice(to: .seconds(15 * 60)) == .seconds(15 * 60))
        #expect(IntervalPolicy.nearestChoice(to: .seconds(20 * 60)) == .seconds(15 * 60))
        #expect(IntervalPolicy.nearestChoice(to: .seconds(50 * 60)) == .seconds(60 * 60))
        #expect(IntervalPolicy.nearestChoice(to: .seconds(24 * 60 * 60)) == IntervalPolicy.maximumBase)
    }

    @Test func baseIsClampedToTheRange() {
        #expect(IntervalPolicy.clampedBase(.seconds(10)) == IntervalPolicy.minimumBase)
        #expect(IntervalPolicy.clampedBase(.seconds(7200)) == .seconds(7200))
        #expect(IntervalPolicy.clampedBase(.seconds(24 * 3600)) == IntervalPolicy.maximumBase)
    }

    @Test(arguments: [
        PollConditions(offline: true),
        PollConditions(asleep: true),
    ])
    func pausedConditionsStop(_ conditions: PollConditions) {
        #expect(IntervalPolicy.schedulerInterval(base: .seconds(60), conditions: conditions) == nil)
    }

    @Test func successWaitsForTheServerFloor() {
        #expect(IntervalPolicy.waitAfterSuccess(serverFloor: nil) == .seconds(60))
        #expect(IntervalPolicy.waitAfterSuccess(serverFloor: .seconds(90)) == .seconds(90))
    }

    @Test func failuresDoubleUpToTheMaximum() {
        #expect(IntervalPolicy.waitAfterFailure(failures: 1, retryAfter: nil) == .seconds(60))
        #expect(IntervalPolicy.waitAfterFailure(failures: 3, retryAfter: nil) == .seconds(240))
        #expect(IntervalPolicy.waitAfterFailure(failures: 50, retryAfter: nil) == IntervalPolicy.maximumBackoff)
    }

    @Test func retryAfterOnlyLengthensTheWait() {
        #expect(IntervalPolicy.waitAfterFailure(failures: 1, retryAfter: .seconds(10)) == .seconds(60))
        #expect(IntervalPolicy.waitAfterFailure(failures: 1, retryAfter: .seconds(3600)) == .seconds(3600))
    }
}
