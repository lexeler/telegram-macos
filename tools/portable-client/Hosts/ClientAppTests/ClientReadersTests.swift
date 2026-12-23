@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientReadersTests: XCTestCase {
    private func open(_ peerId: PeerId) throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        sample.app.main?.open(PeerAndThreadId(peerId: peerId, threadId: nil))
        try sample.settle("messages") { sample.history?.isLoading == false && sample.app.screens["history"]?.count("rows") ?? 0 > 2 }
        return sample
    }

    private func message(_ sample: SampleApp, in peerId: PeerId, _ text: String) throws -> Message {
        try XCTUnwrap(first(sample.account.postbox.transaction { transaction -> Message? in
            var found: Message?
            transaction.withAllMessages(peerId: peerId) {
                if $0.text == text { found = $0 }
                return found == nil
            }
            return found
        }) ?? nil)
    }

    private func menu(_ sample: SampleApp, _ message: Message) -> [[String: Value]] {
        XCTAssertEqual(sample.app.screens["history"]?.emitted?("drawnRow", [.int(Int(message.stableId)), "menu"]), true)
        sample.draw(2)
        return shown(sample)
    }

    private func shown(_ sample: SampleApp) -> [[String: Value]] { sample.app.window?.value("menu").asList?.compactMap(\.fields) ?? [] }

    func testTheMenuFillsInWhenAPrivateMessageWasRead() throws {
        let peer = ClientSample.people[0].peer, sample = try open(peer.id)
        let own = try message(sample, in: peer.id, "Like this one 🙂")
        let before = menu(sample, own)
        XCTAssertTrue(before.contains { $0["branch"] == "read" && $0["title"] == "" })
        try sample.settle("the time") { shown(sample).contains { $0["branch"] == "read" && $0["title"]?.asString?.isEmpty == false } }
        XCTAssertEqual(shown(sample).count, before.count)
    }

    func testAGroupListsReadersAndReactions() throws {
        let sample = try open(ClientSample.trip)
        let first = try XCTUnwrap(self.first(sample.account.postbox.transaction { $0.getMessage(MessageId(peerId: ClientSample.trip, namespace: Namespaces.Message.Cloud, id: 1)) }) ?? nil)
        _ = menu(sample, first)
        try sample.settle("people") { shown(sample).contains { $0["branch"] == "read" && $0["items"]?.asList?.isEmpty == false } }
        let row = try XCTUnwrap(shown(sample).firstIndex { $0["branch"] == "read" }), people = try XCTUnwrap(shown(sample)[row]["items"]?.asList).compactMap(\.fields)
        XCTAssertNotNil(people[0]["accessory"]?.fields?["source"])
        let name = try XCTUnwrap(people.last?["title"]?.asString)
        _ = sample.app.window?.emitted?("menuPick", [.int(row)])
        try sample.settle("the list") { shown(sample).contains { $0["title"]?.asString == name } }
    }

    func testAReaderOpensTheProfile() throws {
        let sample = try open(ClientSample.trip), own = try message(sample, in: ClientSample.trip, "I can drive, three seats are free"), name = sample.app.main?.labels.person(ClientSample.people[2].peer) ?? ""
        _ = menu(sample, own)
        try sample.settle("people") { shown(sample).contains { $0["branch"] == "read" && $0["items"]?.asList?.isEmpty == false } }
        let row = try XCTUnwrap(shown(sample).firstIndex { $0["branch"] == "read" })
        _ = sample.app.window?.emitted?("menuPick", [.int(row)])
        try sample.pick(name)
        try sample.settle("the profile") { sample.page != nil }
        XCTAssertTrue(shown(sample).isEmpty)
    }

    func testTheDocumentDecidesWhereTheRowIs() throws {
        let sample = try SampleApp(self, opensSettings: false), menus = try XCTUnwrap(sample.app.main).menus, account = sample.account.peerId, peer = ClientSample.people[0].peer
        let own = try message(sample, in: peer.id, "Like this one 🙂"), theirs = try message(sample, in: peer.id, "Looks right to me")
        func allows(_ message: Message, _ change: [String: Value] = [:]) -> Bool {
            var facts = ClientReaders.facts(message, peer: peer, cached: nil, account: account, configuration: .defaultValue)
            facts["privateDates"] = false
            return menus.value("chat.read.menu", "visibility", facts.merging(change) { $1 }, slot: "items")?.asList?.isEmpty == false
        }
        XCTAssertTrue(allows(own))
        XCTAssertFalse(allows(theirs))
        XCTAssertFalse(allows(own, ["privateDates": true]))
        XCTAssertFalse(allows(own, ["bot": true]))
        XCTAssertFalse(allows(own, ["user": false, "group": true, "size": 51]))
        XCTAssertTrue(allows(own, ["user": false, "group": true, "size": 50]))
        XCTAssertFalse(allows(own, ["expiry": 60]))
    }
}
