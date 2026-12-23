@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientSendFailuresTests: XCTestCase {
    private let peer = ClientSample.people[3].peer

    private func store(_ sample: SampleApp, _ id: Int32, code: String?, group: Int64? = nil, failed: Bool = true) -> Int {
        let place = MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: id), account = sample.account.peerId
        return first(sample.account.postbox.transaction { transaction -> Int in
            let attributes: [MessageAttribute] = [OutgoingMessageInfoAttribute(uniqueId: Int64(id), flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil, sendErrorCode: code)]
            _ = transaction.addMessages([StoreMessage(id: place, customStableId: nil, globallyUniqueId: Int64(id), groupingKey: group, threadId: nil, timestamp: 1_900_000_000 + id, flags: failed ? [.Failed] : [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                                                       authorId: account, text: "Failure \(id)", attributes: attributes, media: [])], location: .Random)
            return Int(transaction.getMessage(place)?.stableId ?? 0)
        }) ?? 0
    }

    private func left(_ sample: SampleApp, _ id: Int32) -> Bool {
        let place = MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: id)
        return first(sample.account.postbox.transaction { $0.getMessage(place) != nil }) == true
    }

    private func again(_ sample: SampleApp, _ text: String) -> Int {
        let place = peer.id
        return first(sample.account.postbox.transaction { transaction -> Int in
            var count = 0
            transaction.withAllMessages(peerId: place) {
                if $0.text == text, !$0.flags.contains(.Failed) { count += 1 }
                return true
            }
            return count
        }) ?? 0
    }

    private func open(_ code: String?) throws -> (SampleApp, Int) {
        let sample = try SampleApp(self, opensSettings: false), key = store(sample, 901, code: code)
        sample.app.main?.open(PeerAndThreadId(peerId: peer.id, threadId: nil))
        try sample.settle("the failed message") { sample.app.screens["history"]?.value("rows").asList?.contains { $0.fields?["k"]?.asInt == key } == true }
        return (sample, key)
    }

    private func press(_ sample: SampleApp, _ key: Int) throws {
        let history = try XCTUnwrap(sample.app.screens["history"]), title = sample.app.strings.localized("Alert.SendError.Resend")
        let titles = try XCTUnwrap(history.value("ix").fields?[String(key)]?.fields?["aa"]?.asList), index = try XCTUnwrap(titles.firstIndex(of: .string(title)))
        XCTAssertEqual(history.emitted?("drawnRow", [.int(key), "action", .int(index)]), true)
    }

    func testAFailedMessageCanBeSentAgainOrDeleted() throws {
        let (sample, key) = try open(nil), strings = sample.app.strings
        try press(sample, key)
        try sample.settle("the question") { sample.dialog == strings.localized("Alert.SendError.Text") }
        XCTAssertTrue(sample.shows(strings.localized("Alert.SendError.Delete")))
        try sample.tap("dialog-cancel")
        try sample.settle("no question") { sample.dialog.isEmpty }
        XCTAssertTrue(left(sample, 901))
        XCTAssertEqual(again(sample, "Failure 901"), 0)
        try press(sample, key)
        try sample.tap("dialog-ok")
        try sample.settle("a new message") { !left(sample, 901) }
        XCTAssertEqual(again(sample, "Failure 901"), 1)
    }

    func testARefusalThatStaysOffersOnlyDelete() throws {
        let (sample, key) = try open("CHAT_WRITE_FORBIDDEN"), strings = sample.app.strings
        try press(sample, key)
        try sample.settle("the reason") { sample.dialog == strings.localized("ChatSend.Failure.ChatWriteForbidden") }
        XCTAssertFalse(sample.shows(strings.localized("Alert.SendError.Resend")))
        try sample.pick(strings.localized("Alert.SendError.Delete"))
        try sample.settle("nothing left") { !left(sample, 901) }
        XCTAssertEqual(again(sample, "Failure 901"), 0)
    }

    func testOnlyTheFailedMessagesOfAGroupAreTaken() throws {
        let sample = try SampleApp(self, opensSettings: false)
        _ = [store(sample, 911, code: nil, group: 7), store(sample, 912, code: nil, group: 7), store(sample, 913, code: nil, group: 7, failed: false), store(sample, 914, code: nil)]
        let peerId = peer.id
        func group(_ id: Int32) -> [Int32] {
            first(sample.account.postbox.transaction { ClientSendFailures.group($0, MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: id)).map(\.id).sorted() }) ?? []
        }
        XCTAssertEqual(group(911), [911, 912])
        XCTAssertEqual(group(913), [])
        XCTAssertEqual(group(914), [914])
    }

    func testAFailureInTheOpenChatIsExplainedOnce() throws {
        let (sample, _) = try open(nil), strings = sample.app.strings, main = try XCTUnwrap(sample.app.main), history = try XCTUnwrap(sample.history)
        main.history(history, refused: "PEER_FLOOD")
        try sample.settle("the reason") { sample.dialog == strings.localized("Chat.SendMessageErrorFlood") }
        XCTAssertTrue(sample.shows(strings.localized("Generic.ErrorMoreInfo")))
        try sample.tap("dialog-ok")
        try sample.settle("no reason") { sample.dialog.isEmpty }
        main.history(history, refused: "TOPIC_CLOSED")
        try sample.settle("another reason") { sample.dialog == strings.localized("Chat.Input.TopicClosed") }
        XCTAssertFalse(sample.shows(strings.localized("Generic.ErrorMoreInfo")))
    }
}
