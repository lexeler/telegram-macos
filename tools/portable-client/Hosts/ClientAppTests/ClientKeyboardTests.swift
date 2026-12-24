@testable import ClientApp
import Foundation
import Postbox
import TelegramCore
import XCTest

final class ClientKeyboardTests: XCTestCase {
    private func button(_ title: String, _ action: ReplyMarkupButtonAction = .text) -> ReplyMarkupButton { ReplyMarkupButton(title: title, titleWhenForwarded: nil, action: action, style: nil) }

    func testKeysFillTheWidth() {
        let keys = ClientKeyboard.keys([[button("A"), button("B"), button("C")], [button("D")]], in: CGRect(x: 10, y: 20, width: 200, height: 70))
        XCTAssertEqual(keys.map(\.title), ["A", "B", "C", "D"])
        XCTAssertEqual(keys[2].frame.maxX, 210)
        XCTAssertEqual(keys[3].frame, CGRect(x: 10, y: 56, width: 200, height: 34))
        XCTAssertEqual(keys[1].frame.minX - keys[0].frame.maxX, ClientKeyboard.gap)
        XCTAssertEqual(ClientKeyboard.height(2), 70)
        XCTAssertEqual(ClientKeyboard.height(0), 0)
    }

    func testOnlySupportedActionsWork() {
        let data = MemoryBuffer(data: Data([1]))
        func request(_ type: ReplyMarkupButtonRequestPeerType) -> ReplyMarkupButtonAction { .requestPeer(peerType: type, buttonId: 1, maxQuantity: 1) }
        for action in [.callback(requiresPassword: false, data: data), .callback(requiresPassword: true, data: data), .urlAuth(url: "https://telegram.org", buttonId: 1), request(.user(.init(isBot: nil, isPremium: nil)))] as [ReplyMarkupButtonAction] { XCTAssertTrue(ClientKeyboard.works(action)) }
        for action in [.payment, .requestMap, .setupPoll(isQuiz: nil), .openWebView(url: "https://telegram.org", simple: true), request(.createBot(.init(suggestedName: nil, suggestedUsername: nil)))] as [ReplyMarkupButtonAction] { XCTAssertFalse(ClientKeyboard.works(action)) }
    }
}
