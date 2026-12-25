import AppWiring
import PeerInfoUI
import TelegramContext
import XCTest

final class PeerInfoWiringTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.peerInfoMakeInviteLinksManager)
        super.tearDown()
    }

    func testConfigureFillsTheHooksOnlyTheMacSetBefore() {
        var hooks = PeerInfoUIHooks.placeholder
        XCTAssertNil(hooks.members)
        XCTAssertNil(hooks.profileMedia)
        XCTAssertNil(hooks.makeMediaPhotosPage())

        configurePeerInfoUIHooks(&hooks)
        XCTAssertNotNil(hooks.members)
        XCTAssertNotNil(hooks.profileMedia)
        XCTAssertEqual(hooks.makeMediaPhotosPage()?.onTheTop, true)
    }

    func testRegisterAppActionsGivesTheProfileOfAChannelItsInviteLinks() {
        XCTAssertFalse(AppActions.isRegistered(.peerInfoMakeInviteLinksManager))
        registerPeerInfoAppActions()
        XCTAssertTrue(AppActions.isRegistered(.peerInfoMakeInviteLinksManager))
    }
}
