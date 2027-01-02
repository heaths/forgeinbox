import AppKit
import CoreSpotlight
import Testing
@testable import ForgeInbox

@MainActor
struct AppDelegateTests {
    @Test func opensOnlyItemsChosenInSpotlight() {
        let delegate = AppDelegate()
        var opened: [String] = []
        delegate.onOpenItem = { opened.append($0) }

        let chosen = NSUserActivity(activityType: CSSearchableItemActionType)
        chosen.userInfo = [CSSearchableItemActivityIdentifier: "account:1"]
        #expect(delegate.application(.shared, continue: chosen) { _ in })

        let other = NSUserActivity(activityType: "dev.heaths.other")
        #expect(!delegate.application(.shared, continue: other) { _ in })
        #expect(opened == ["account:1"])
    }
}
