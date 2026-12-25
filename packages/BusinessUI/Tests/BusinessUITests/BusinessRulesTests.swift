import Foundation
import XCTest
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
@testable import BusinessUI

final class BusinessRulesTests: XCTestCase {
    private let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))

    private func enqueue(_ result: [MessageId?], startsShortcut: Bool) -> (tracked: [MessageId], delivered: [[MessageId?]], completed: Bool) {
        var tracked: [MessageId] = []
        var delivered: [[MessageId?]] = []
        var completed = false
        _ = Signal<[MessageId?], NoError> { subscriber in
            AutomaticBusinessMessageSetupChatContents.deliverEnqueued(result, to: subscriber, startsShortcut: startsShortcut, track: { tracked.append($0) })
            return EmptyDisposable
        }.start(next: { delivered.append($0) }, completed: { completed = true })
        return (tracked, delivered, completed)
    }

    func testTheFirstMessagesOfANewShortcutAreTrackedInOrderAndSkipTheUnsent() {
        let first = MessageId(peerId: peer, namespace: 0, id: 1)
        let second = MessageId(peerId: peer, namespace: 0, id: 2)
        let outcome = enqueue([first, nil, second], startsShortcut: true)
        XCTAssertEqual(outcome.tracked, [first, second])
        XCTAssertEqual(outcome.delivered, [[first, nil, second]])
        XCTAssertTrue(outcome.completed)
    }

    func testMessagesSentIntoAnExistingShortcutAreDeliveredButNeverTracked() {
        let first = MessageId(peerId: peer, namespace: 0, id: 1)
        let outcome = enqueue([first], startsShortcut: false)
        XCTAssertEqual(outcome.tracked, [])
        XCTAssertEqual(outcome.delivered, [[first]])
        XCTAssertTrue(outcome.completed)
    }

    func testAShortcutNameHoldsFortyCharactersAndNotOneMore() {
        XCTAssertTrue(BusinessCustomChats.acceptsQuickReplyShortcut(String(repeating: "a", count: 40)))
        XCTAssertFalse(BusinessCustomChats.acceptsQuickReplyShortcut(String(repeating: "\u{3042}", count: 41)))
        XCTAssertTrue(BusinessCustomChats.acceptsQuickReplyShortcut("a"))
    }

    func testTheChatPickerOffersTheFourFilterCategoriesEachWithItsOwnPeer() {
        let names = ["existingChats", "newChats", "contacts", "nonContacts"]
        let ids = names.compactMap { BusinessChatPicker.category($0)?.peer.id }
        XCTAssertEqual(ids.count, 4)
        XCTAssertEqual(Set(ids).count, 4)
        XCTAssertNil(BusinessChatPicker.category("archived"))
        XCTAssertNil(BusinessChatPicker.category(""))
    }
}
