import AppWiring
import ChatCore
import Postbox
import TelegramContext
import TelegramCore
import XCTest

final class ChatHistoryWiringTests: WiringTestCase {
    func testManagingABotFromItsEmptyChatGoesToItsProfile() throws {
        let context = try account()
        var asked = 0
        let navigation = self.navigation
        context.bindings = AccountContextBindings(rootNavigation: { asked += 1; return navigation })
        ChatHistoryUIHooks.install(AppHooks.history)
        ChatHistoryUIHooks.shared.pushEditPeerInfo(context, PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77)))
        XCTAssertGreaterThanOrEqual(asked, 1)
    }
}
