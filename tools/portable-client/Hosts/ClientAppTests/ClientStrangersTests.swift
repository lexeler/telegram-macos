@testable import ClientApp
import ClientTestSupport
import Foundation
import LoomCore
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientStrangersTests: XCTestCase {
    private typealias Bar = ClientStranger.Bar

    private let seller = ClientSample.seller, refusing = ClientSample.refusing, courier = ClientSample.courier, organizer = ClientSample.organizer, neighbour = ClientSample.neighbour, raffle = ClientSample.raffle, deals = ClientSample.deals
    private let warned: PeerStatusSettings.Flags = [.canReport, .canBlock]

    private func opened(_ id: PeerId, _ bar: Bar?) throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try open(id, bar, in: sample)
        return sample
    }

    private func open(_ id: PeerId, _ bar: Bar?, in sample: SampleApp) throws {
        sample.app.main?.open(id)
        try sample.settle("chat with \(bar?.rawValue ?? "no") bar") { sample.history?.peerId == id && self.bar(sample) == bar && sample.shows("stranger") == (bar != nil) }
    }

    private func bar(_ sample: SampleApp) -> Bar? { sample.app.main?.strangers.bar }

    private func texts(_ sample: SampleApp) -> [String] {
        var texts: [String] = []
        sample.app.screens["stranger"]?.root.forEachDescendant { if $0.kind == .text, !$0.style.text.isEmpty { texts.append($0.style.text) } }
        return texts
    }

    private func shows(_ expected: [String], in sample: SampleApp) throws { try sample.settle("\(expected)") { texts(sample) == expected } }

    private func change(_ sample: SampleApp, _ id: PeerId, _ update: @escaping (inout PeerStatusSettings) -> Void) { let _ = sample.account.postbox.transaction { ClientSample.setStatus($0, id, update) }.start() }

    private func user(_ sample: SampleApp, _ id: PeerId) -> CachedUserData? { first(sample.account.postbox.transaction { $0.getPeerCachedData(peerId: id) as? CachedUserData }) ?? nil }

    private func answer(_ sample: SampleApp, _ text: String, _ button: String = "dialog-ok") throws {
        try sample.settle(text) { sample.dialog == text }
        try sample.tap(button)
        try sample.settle("no question") { sample.dialog.isEmpty }
    }

    func testTheRulesOfTheAppChooseTheBar() throws {
        let sample = try opened(seller, .contact), strangers = try XCTUnwrap(sample.app.main?.strangers)
        func panel(_ settings: PeerStatusSettings, addable: Bool = true, bot: Bool = false, blocked: Bool = false, restricted: Bool = false, topic: ChatHeaderFacts.Topic? = nil, channel: ChatHeaderFacts.Channel? = nil) -> String? {
            strangers.plan(ChatHeaderFacts(width: 0, mode: "history", peerId: "1", accountId: "2", peer: true, mainPeer: true, bot: bot, blocked: blocked, restricted: restricted, fee: settings.paidMessageStars != nil,
                                           channel: channel, topic: topic, status: .init(settings, addable: addable)))?["panel"]?.asString
        }
        let all = warned.union(.canAddContact), request = PeerStatusSettings(flags: all, requestChatTitle: "Club", requestChatDate: 1)
        XCTAssertEqual(panel(.init(flags: all)), "contact")
        XCTAssertEqual(panel(.init(flags: .canAddContact)), "contact")
        XCTAssertEqual(panel(.init(flags: all), addable: false), "report")
        XCTAssertEqual(panel(.init(flags: .canReport), addable: false), "report")
        XCTAssertEqual(panel(.init(flags: .canBlock), addable: false), "none")
        XCTAssertEqual(panel(.init(flags: .canShareContact)), "share")
        XCTAssertEqual(panel(request), "request")
        XCTAssertEqual(panel(.init(flags: all, requestChatTitle: "Club")), "contact")
        XCTAssertEqual(panel(.init(flags: warned, botInviterId: seller), bot: true), "invitedBot")
        XCTAssertEqual(panel(.init(flags: .canBlock, botInviterId: seller), bot: true, blocked: true), "none")
        XCTAssertEqual(panel(.init(flags: warned), bot: true), "report")
        XCTAssertEqual(panel(.init(flags: [])), "none")
        XCTAssertEqual(panel(.init(flags: .spam)), "none")
        XCTAssertEqual(panel(.init(flags: all, paidMessageStars: StarsAmount(value: 5, nanos: 0))), "paid")
        XCTAssertEqual(panel(.init(flags: all), restricted: true), "none")
        XCTAssertEqual(panel(.init(flags: .canReport), addable: false, topic: .init(closed: true, owned: false), channel: .init(admin: true, creator: false)), "restart")
    }

    func testTheBarFollowsTheStateOfTheChat() throws {
        let sample = try opened(seller, .contact)
        try shows(["Add Contact", "Block User"], in: sample)
        change(sample, seller) { $0.flags = .canAddContact }
        try shows(["Add Ines to Contacts"], in: sample)
        change(sample, seller) { [warned] in $0.flags = warned.union([.canAddContact, .autoArchived]) }
        try shows(["Block User", "Unarchive"], in: sample)
        change(sample, seller) { $0.flags = .canReport }
        try sample.settle("only a report") { bar(sample) == .report && texts(sample) == ["Report Spam"] }
        change(sample, seller) { $0.paidMessageStars = StarsAmount(value: 5, nanos: 0) }
        try sample.settle("nothing instead of the paid bar") { bar(sample) == nil && !sample.shows("stranger") }
        change(sample, seller) { [warned] in $0 = PeerStatusSettings(flags: warned.union(.canAddContact)) }
        try sample.settle("the bar again") { bar(sample) == .contact }
        let _ = sample.account.postbox.transaction { [seller] in $0.replaceContactPeerIds($0.getContactPeerIds().union([seller])) }.start()
        try sample.settle("a contact can only be reported") { bar(sample) == .report }
        change(sample, seller) { $0.flags = [] }
        try sample.settle("no bar") { bar(sample) == nil && !sample.shows("stranger") }
    }

    func testAKnownPersonHasNoBarAndEveryChatHasItsOwn() throws {
        let sample = try opened(SamplePeers.id(2), nil)
        for (id, expected) in [(neighbour, Bar.share), (deals, .report), (raffle, .invitedBot), (organizer, .request), (courier, .contact)] { try open(id, expected, in: sample) }
        try open(sample.account.peerId, nil, in: sample)
    }

    func testScheduledMessagesHaveNoBar() throws {
        let sample = try opened(seller, .contact)
        XCTAssertEqual(sample.app.main?.handle("scheduledOpened", []), true)
        try sample.settle("the scheduled messages") { sample.history?.isScheduled == true && bar(sample) == nil && !sample.shows("stranger") }
        XCTAssertEqual(sample.app.main?.handle("scheduledClosed", []), true)
        try sample.settle("the bar again") { sample.history?.isScheduled == false && bar(sample) == .contact }
    }

    func testAddingAPersonTakesTheNameOfTheFormAndClosesTheBar() throws {
        let sample = try opened(seller, .contact)
        try sample.tap("add")
        try sample.settle("the form") { sample.sheet == "New Contact" && sample.app.screens["modal"]?.value("firstName").asString == "Ines" && sample.shows("sharePhone") }
        XCTAssertEqual(sample.app.screens["modal"]?.value("lastName").asString, "Moreau")
        sample.app.screens["modal"]?.show(["lastName": "from the market", "note": "Sells kites"])
        try sample.tap("modal-primary")
        try sample.settle("a contact") { sample.sheet.isEmpty && bar(sample) == nil && sample.app.window?.value("chat").fields?["title"] == "Ines from the market" }
        XCTAssertEqual(user(sample, seller)?.note?.text, "Sells kites")
        XCTAssertEqual(first(sample.account.postbox.transaction { [seller] in $0.isPeerContact(peerId: seller) }), true)
    }

    func testARefusedContactKeepsTheForm() throws {
        let sample = try opened(refusing, .contact)
        try sample.tap("add")
        try sample.settle("the form") { sample.app.screens["modal"]?.value("firstName").asString == "Pavel" }
        try sample.tap("modal-primary")
        try answer(sample, "An error occurred. Please try again later.")
        XCTAssertEqual(sample.sheet, "New Contact")
        XCTAssertEqual(bar(sample), .contact)
    }

    func testBlockingAPersonOffersToReportAndToDeleteTheChat() throws {
        let sample = try opened(seller, .contact)
        try sample.tap("block")
        try sample.settle("both options") { sample.sheet == "Manage User" && sample.app.screens["modal"]?.value("selection") == [true, true] }
        for text in ["Do you want to block Ines from messaging and calling you on Telegram?", "Report Spam", "Delete this Chat", "Block Ines"] { XCTAssertTrue(sample.shows(text), text) }
        try sample.tap("modal-primary")
        try sample.settle("no chat") { sample.history == nil && !sample.chats.contains(self.seller) && !sample.shows("stranger") }
        XCTAssertEqual(user(sample, seller)?.isBlocked, true)
    }

    func testABlockedPersonCanKeepTheChat() throws {
        let sample = try opened(seller, .contact)
        try sample.tap("block")
        try sample.settle("the options") { sample.sheet == "Manage User" }
        try sample.tap("option-1")
        try sample.settle("only the report") { sample.app.screens["modal"]?.value("selection") == [true, false] }
        try sample.tap("modal-primary")
        try sample.settle("no bar") { sample.sheet.isEmpty && bar(sample) == nil }
        XCTAssertEqual(sample.history?.peerId, seller)
        XCTAssertTrue(sample.chats.contains(seller))
        XCTAssertEqual(user(sample, seller)?.isBlocked, true)
    }

    func testAReportGoesOutOnceWithWhatWasChosen() {
        var sent: [String] = []
        func note<T>(_ text: String, _ value: T) -> Signal<T, NoError> { Signal { subscriber in
            sent.append(text)
            subscriber.putNext(value)
            subscriber.putCompletion()
            return EmptyDisposable
        } }
        let safety = ChatPeerSafety(block: { note("block \($0 == self.seller)", ()) |> ignoreValues }, report: { note("report \($0 == self.seller)", ()) }, reportInvitation: { _ in .never() }, removeChat: { note("remove \($0 == self.deals) \($1)", ()) })
        for (reports, deletes, expected) in [(true, true, ["block true", "remove true true"]), (false, true, ["block true", "remove true false"]), (true, false, ["block true", "report true"]), (false, false, ["block true"])] {
            sent = []
            let done = expectation(description: "\(expected)")
            let _ = safety.block(seller, in: deals, reports: reports, deletes: deletes).start(completed: { done.fulfill() })
            wait(for: [done], timeout: 5)
            XCTAssertEqual(sent, expected)
        }
        sent = []
        XCTAssertNotNil(first(safety.reportSpam(deals)))
        XCTAssertEqual(sent, ["report false", "remove true true"])
    }

    func testReportSpamInAGroupAsksAndLeavesIt() throws {
        let sample = try opened(deals, .report)
        try shows(["Report Spam"], in: sample)
        try sample.tap("report")
        try answer(sample, "Report Spam and Leave Group?", "dialog-cancel")
        XCTAssertEqual(bar(sample), .report)
        try sample.tap("report")
        try answer(sample, "Report Spam and Leave Group?")
        try sample.settle("no group") { sample.history == nil && !sample.chats.contains(self.deals) }
    }

    func testASecondPressAsksNothingWhileTheFirstRequestRuns() throws {
        let sample = try opened(deals, .report), press = try XCTUnwrap(sample.app.screens["stranger"]?.emitted), ask = try XCTUnwrap(sample.app.window?.emitted)
        XCTAssertTrue(press("reportSpam", [""]))
        try sample.settle("the question") { sample.dialog == "Report Spam and Leave Group?" }
        XCTAssertTrue(ask("answered", ["ok"]))
        XCTAssertTrue(press("reportSpam", [""]))
        sample.draw()
        XCTAssertEqual(sample.dialog, "")
        try sample.settle("no group") { sample.history == nil && !sample.chats.contains(self.deals) }
    }

    func testThePageOfALeftGroupClosesWithIt() throws {
        let sample = try opened(deals, .report)
        try sample.tap("report")
        try answer(sample, "Report Spam and Leave Group?")
        sample.app.main?.pages.profile(deals)
        try sample.settle("neither the page nor the group") { sample.page == nil && sample.history == nil && !sample.chats.contains(self.deals) }
    }

    func testReportSpamForAPersonOpensTheSameOptionsAsBlocking() throws {
        let sample = try opened(seller, .contact)
        change(sample, seller) { $0.flags = .canReport }
        try shows(["Report Spam"], in: sample)
        try sample.tap("report")
        try sample.settle("the options") { sample.sheet == "Manage User" && sample.dialog.isEmpty }
    }

    func testABotAddedByAStrangerReportsTheInvitationAndIsBlockedApart() throws {
        let sample = try opened(raffle, .invitedBot)
        try shows(["Report Spam", "Block Bot"], in: sample)
        try sample.tap("report")
        try answer(sample, "Report the person who invited you to this bot?")
        try shows(["Block Bot"], in: sample)
        XCTAssertEqual(sample.app.window?.value("toast").asString, "Invitation reported.")
        XCTAssertEqual(sample.history?.peerId, raffle)
        try sample.tap("blockBot")
        try answer(sample, "Do you want to block Raffle from messaging and calling you on Telegram?")
        try sample.settle("no bar") { bar(sample) == nil }
        XCTAssertEqual(user(sample, raffle)?.isBlocked, true)
        XCTAssertEqual(sample.history?.peerId, raffle)
    }

    func testAChatReturnsFromTheArchiveWithSound() throws {
        let sample = try opened(courier, .contact)
        XCTAssertFalse(sample.chats.contains(courier))
        let _ = sample.account.postbox.transaction { [courier] in $0.updateCurrentPeerNotificationSettings([courier: TelegramPeerNotificationSettings.defaultSettings.withUpdatedMuteState(.muted(until: .max))]) }.start()
        change(sample, courier) { $0.phoneCountry = "NO" }
        try sample.settle("muted") { sample.app.window?.value("chat").fields?["muted"] == true }
        try sample.tap("unarchive")
        try shows(["Add Lena to Contacts"], in: sample)
        try sample.settle("the chat with sound among the others") { sample.chats.contains(self.courier) && sample.app.window?.value("chat").fields?["muted"] == false }
        XCTAssertEqual(user(sample, courier)?.peerStatusSettings, PeerStatusSettings(flags: .canAddContact, phoneCountry: "NO"))
    }

    func testAnUnarchivedStatusKeepsTheDetailsOfPeopleOnly() {
        let status = PeerStatusSettings(flags: [.canReport, .canBlock, .autoArchived, .canShareContact], phoneCountry: "NO", botInviterId: seller)
        XCTAssertEqual(status.unarchived(keepsDetails: true), PeerStatusSettings(flags: .canShareContact, phoneCountry: "NO", botInviterId: seller))
        XCTAssertEqual(status.unarchived(), PeerStatusSettings(flags: .canShareContact))
    }

    func testARequestNamesTheChatAndExplainsItself() throws {
        let sample = try opened(organizer, .request)
        try sample.settle("the names") { texts(sample).joined().contains("Greta Olsen is an admin of Harbour Swimmers, a group you requested to join.") }
        try sample.tap("request")
        try sample.settle("the explanation") { sample.dialog.hasPrefix("You received this message because you requested to join Harbour Swimmers on ") }
        try sample.tap("dialog-ok")
        try sample.tap("dismiss")
        try sample.settle("no bar") { bar(sample) == nil }
    }

    func testAClosedBarStaysClosed() throws {
        let sample = try opened(seller, .contact)
        try sample.tap("dismiss")
        try sample.settle("no bar") { bar(sample) == nil && !sample.shows("stranger") }
        try open(SamplePeers.id(2), nil, in: sample)
        try open(seller, nil, in: sample)
        XCTAssertEqual(user(sample, seller)?.peerStatusSettings?.flags, [])
        XCTAssertEqual(user(sample, seller)?.isSuspiciousPeer, false)
    }

    func testSharingSendsTheOwnContactAndClosesTheBar() throws {
        let sample = try opened(neighbour, .share)
        try shows(["Share My Contact Info"], in: sample)
        sample.app.screens["stranger"]?.activate(try XCTUnwrap(sample.element("share")), .zero, .zero, 0)
        try sample.settle("no bar") { bar(sample) == nil }
        let account = sample.account.peerId
        XCTAssertNotNil(first(sample.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: neighbour, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 10, fixedCombinedReadStates: nil)) { view, _, _ in
            view.entries.last?.message.media.contains { ($0 as? TelegramMediaContact)?.peerId == account } == true
        })
    }

    func testARequestGoesOnWhileAnotherChatIsOpen() throws {
        let sample = try opened(deals, .report)
        try sample.tap("report")
        try answer(sample, "Report Spam and Leave Group?")
        try open(raffle, .invitedBot, in: sample)
        try sample.open("chat-info", "Info")
        try sample.settle("the group left") { !sample.chats.contains(self.deals) }
        XCTAssertEqual(sample.history?.peerId, raffle)
        XCTAssertEqual(sample.title, "Info")
        try sample.leave()
        try sample.tap("report")
        try sample.settle("a question of its own") { sample.dialog == "Report the person who invited you to this bot?" }
    }

    func testTheServerIsAskedForTheSettingsOfAGroup() throws {
        let sample = try opened(SamplePeers.id(2), nil), asked = "messages.getPeerSettings"
        MTLogSetEnabled(true)
        defer { MTLogSetEnabled(false) }
        func requests() throws -> Int { try sample.written().filter { $0.name.hasPrefix(clientTestLogs.path) }.reduce(0) { $0 + String(decoding: $1.data, as: UTF8.self).components(separatedBy: asked).count - 1 } }
        let before = try requests()
        try open(ClientSample.trip, nil, in: sample)
        sample.draw(20)
        XCTAssertGreaterThan(try requests(), before)
    }
}
