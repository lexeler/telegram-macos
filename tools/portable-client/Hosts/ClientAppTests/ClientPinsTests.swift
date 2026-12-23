@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientPinsTests: XCTestCase {
    private func open(_ chat: String) throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.chat(chat)
        try sample.settle("pins") { sample.shows("dismiss") && sample.history?.isLoading == false }
        return sample
    }

    private func panel(_ sample: SampleApp) -> LoomRecord? {
        guard case let .record(panel)? = sample.app.screens["pins"]?.value("panel") else { return nil }
        return panel
    }

    private func label(_ sample: SampleApp, _ name: String) -> String { panel(sample)?["items"]?.asList?.last?.fields?[name]?.asString ?? "" }
    private func isShown(_ sample: SampleApp) -> Bool { sample.app.window?.value("pins") == .bool(true) }
    private func count(_ sample: SampleApp) -> Int? { sample.app.window?.value("pinned").fields?["count"]?.asInt }

    private func menu(_ sample: SampleApp, _ message: Int32) throws {
        let history = try XCTUnwrap(sample.app.main?.pinned.list ?? sample.history), main = try XCTUnwrap(sample.app.main)
        let found = try XCTUnwrap(history.message(MessageId(peerId: history.peerId, namespace: Namespaces.Message.Cloud, id: message)))
        main.history(history, menu: found, asGroup: true)
        sample.draw()
    }

    private func dismissAll(_ sample: SampleApp, _ title: String) throws {
        try sample.settle(title) { sample.shows(title) }
        XCTAssertEqual(sample.app.screens["pinned-action"]?.emitted?("partTap", []), true)
        sample.draw()
    }

    func testEveryClickGoesToTheOlderPin() throws {
        let sample = try open("Design Review")
        XCTAssertEqual(label(sample, "headerLabel"), "Pinned message")
        XCTAssertEqual(label(sample, "messageLabel"), "New layouts are out for every size")
        XCTAssertEqual(panel(sample)?["totalCount"], .int(3))
        XCTAssertEqual(panel(sample)?["pinIndex"], .int(0))
        try sample.tap("open")
        try sample.settle("the second pin") { label(sample, "headerLabel") == "Pinned message #2" }
        sample.draw(20)
        XCTAssertEqual(panel(sample)?["items"]?.asList?.count, 1)
        try sample.tap("open")
        try sample.settle("the first pin") { label(sample, "headerLabel") == "Pinned message #1" }
        let first = try XCTUnwrap(sample.app.main?.pinned.pins.first)
        try sample.tap("open")
        try sample.settle("the message") { sample.history?.message(first.id) != nil }
        try sample.settle("the newest pin") { label(sample, "headerLabel") == "Pinned message" }
    }

    func testTheListShowsOnlyPinsAndLeadsBack() throws {
        let sample = try open("Design Review")
        try sample.tap("dismiss")
        try sample.settle("the list") { sample.app.main?.pinned.list?.count ?? 0 > 0 && self.count(sample) == 3 }
        let list = try XCTUnwrap(sample.app.main?.pinned.list), pins = try XCTUnwrap(sample.app.main?.pinned.pins)
        XCTAssertTrue(sample.app.screens["history"] === list.screen)
        XCTAssertTrue(pins.allSatisfy { list.message($0.id) != nil })
        XCTAssertNil(list.message(MessageId(peerId: list.peerId, namespace: Namespaces.Message.Cloud, id: 41)))
        XCTAssertFalse(sample.shows("draft"))
        try sample.settle("the title") { sample.texts("pinned-top").contains("3 Pinned Messages") }
        XCTAssertTrue(sample.shows("Unpin All 3 Messages"))
        try menu(sample, 40)
        XCTAssertFalse(sample.shows("Reply"))
        try sample.pick("SHOW MESSAGE")
        try sample.settle("the chat") { sample.app.main?.pinned.list == nil && sample.shows("draft") }
        XCTAssertTrue(sample.app.screens["history"] === sample.history?.screen)
        try sample.settle("the message") { sample.history?.message(pins[0].id) != nil }
        try sample.tap("dismiss")
        try sample.settle("the list again") { sample.shows("pinned-close") }
        sample.app.window?.send("escape")
        try sample.settle("the chat again") { sample.shows("draft") }
        XCTAssertNil(sample.app.main?.pinned.list)
    }

    func testUnpinningAsksAndUpdatesTheBar() throws {
        let sample = try open("Design Review")
        try menu(sample, 205)
        try sample.pick("Unpin")
        try sample.settle("the question") { sample.dialog == "Would you like to unpin this message?" }
        try sample.pick("dialog-cancel")
        XCTAssertEqual(sample.app.main?.pinned.pins.count, 3)
        try menu(sample, 205)
        try sample.pick("Unpin")
        try sample.settle("the question") { !sample.dialog.isEmpty }
        try sample.pick("dialog-ok")
        try sample.settle("two pins") { self.panel(sample)?["totalCount"] == .int(2) }
        XCTAssertEqual(sample.app.main?.pinned.pins.map(\.id.id), [40, 120])
        try menu(sample, 205)
        try sample.pick("Pin")
        try sample.settle("three pins") { self.panel(sample)?["totalCount"] == .int(3) }
        try sample.tap("dismiss")
        try dismissAll(sample, "Unpin All 3 Messages")
        try sample.settle("the question") { sample.dialog == "Do you want to unpin all 3 messages in this chat?" }
        try sample.pick("dialog-ok")
        try sample.settle("no pins") { !self.isShown(sample) && sample.shows("draft") }
        XCTAssertEqual(sample.app.main?.pinned.pins.count, 0)
    }

    func testOnePinHasItsPictureAndCloses() throws {
        let sample = try open("Mira Lindqvist")
        let row = panel(sample)?["items"]?.asList?.last?.fields
        XCTAssertEqual(row?["hasMedia"], .bool(true))
        XCTAssertTrue(row?["thumbImage"]?.asString?.hasPrefix("client-pin:") == true)
        XCTAssertEqual(panel(sample)?["totalCount"], .int(1))
        try sample.tap("dismiss")
        try sample.settle("the question") { !sample.dialog.isEmpty }
        try sample.pick("dialog-ok")
        try sample.settle("no bar") { !self.isShown(sample) }
        try sample.chat("Design Review")
        try sample.settle("the other bar") { self.panel(sample)?["totalCount"] == .int(3) && self.isShown(sample) }
        try sample.chat("Noor Haddad")
        try sample.settle("no bar") { !self.isShown(sample) }
    }

    func testAMemberWithoutTheRightHidesPins() throws {
        let sample = try open("Design Review")
        let group = try XCTUnwrap(sample.history?.peerId)
        let _ = sample.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([group].compactMap { transaction.getPeer($0) as? TelegramGroup }.map {
                $0.updateDefaultBannedRights(TelegramChatBannedRights(flags: .banPinMessages, untilDate: .max), version: 2)
            }) { $1 }
        }.start()
        try sample.tap("dismiss")
        try sample.settle("the button") { sample.shows("Don't Show Pinned Messages") }
        try dismissAll(sample, "Don't Show Pinned Messages")
        try sample.settle("no bar") { !self.isShown(sample) && sample.shows("draft") }
        XCTAssertEqual(sample.app.main?.pinned.pins.count, 3)
        try sample.chat("Mira Lindqvist")
        try sample.settle("another chat") { sample.history?.peerId != group }
        try sample.chat("Design Review")
        try sample.settle("the group") { sample.app.main?.pinned.pins.count == 3 }
        XCTAssertFalse(isShown(sample))
    }

    func testATopicShowsOnlyItsOwnPins() throws {
        let sample = try SampleApp(self, opensSettings: false), main = try XCTUnwrap(sample.app.main), forum = ClientSample.forum.id
        func open(_ topic: Int64) throws {
            main.open(PeerAndThreadId(peerId: forum, threadId: topic))
            try sample.settle("topic \(topic)") { sample.history?.place.threadId == topic && sample.history?.isLoading == false }
        }
        try open(5)
        XCTAssertFalse(isShown(sample))
        let sketch = try XCTUnwrap(first(sample.account.postbox.transaction { transaction in
            var found: Message?
            transaction.withAllMessages(peerId: forum, namespace: Namespaces.Message.Cloud) {
                if $0.text == "Collect sketches here" { found = $0 }
                return true
            }
            return found
        }) ?? nil)
        main.pinned.update(.pin(id: sketch.id, silent: true, forThisPeerOnlyIfPossible: false), sketch.id)
        try sample.settle("the bar") { self.isShown(sample) }
        XCTAssertEqual(label(sample, "messageLabel"), "Collect sketches here")
        try open(4)
        sample.draw(20)
        XCTAssertFalse(isShown(sample))
        try open(5)
        try sample.settle("the bar again") { self.isShown(sample) }
    }

    func testHiddenPinsAreKept() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hidden-pins-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(5)), other = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(5))
        ClientHiddenPins(file).hide([MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 7)])
        let read = ClientHiddenPins(file)
        XCTAssertTrue(read.contains(MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 7)))
        XCTAssertFalse(read.contains(MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 8)))
        XCTAssertFalse(read.contains(MessageId(peerId: other, namespace: Namespaces.Message.Cloud, id: 7)))
    }
}
