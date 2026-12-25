import AppWiring
import FeatureNavigation
import GroupCallScreenUI
import LoomUI
import PeerInfoUI
import PollResultsUI
import TelegramContext
import XCTest

final class PageWiringTests: XCTestCase {
    func testPollsGroupCallsAndFeaturesAreConnectedForEveryApp() {
        AppHooks.install { nil }
        XCTAssertNotNil(PollResultsHooks.shared.pollComposer)
        XCTAssertNil(PollResultsHooks.shared.agentRewrite)
        XCTAssertNotNil(GroupCallScreenUIHooks.shared.callRoom)
        XCTAssertNotNil(GroupCallScreenUIHooks.shared.settingsSession)
        XCTAssertNil(GroupCallScreenUIHooks.shared.findRichInput(LoomHostView(frame: .zero), "missing"))
        XCTAssertFalse(FeatureNavigationHooks.shared.hasFeatureModal(.previewSender, nil))
    }

    func testFragmentNamesInAProfileAreAnsweredForEveryApp() {
        AppActions.unregister(.peerInfoOpenFragment)
        XCTAssertFalse(AppActions.isRegistered(.peerInfoOpenFragment))
        AppHooks.install { nil }
        XCTAssertTrue(AppActions.isRegistered(.peerInfoOpenFragment))
    }
}
