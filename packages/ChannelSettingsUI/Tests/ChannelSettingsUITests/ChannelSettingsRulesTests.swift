import Foundation
import XCTest
import FeatureNavigation
import TelegramContext
import TelegramCore
@testable import ChannelSettingsUI

final class ChannelSettingsRulesTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.featureShowInactiveChannels)
        super.tearDown()
    }

    func testAReactionIsNamedByItsKind() {
        XCTAssertEqual(reactionId(.builtin("\u{1F44D}")), "\u{1F44D}")
        XCTAssertEqual(reactionId(.custom(5)), "custom:5")
        XCTAssertEqual(reactionId(.stars), "stars")
    }

    func testDifferentReactionsNeverShareAName() {
        let names = [reactionId(.custom(5)), reactionId(.custom(6)), reactionId(.stars), reactionId(.builtin("\u{2B50}"))]
        XCTAssertEqual(Set(names).count, 4)
    }

    func testInstallingRegistersTheInactiveChannelsAction() {
        XCTAssertFalse(AppActions.isRegistered(.featureShowInactiveChannels))
        InactiveChannelsAppActions.install()
        XCTAssertTrue(AppActions.isRegistered(.featureShowInactiveChannels))
    }
}
