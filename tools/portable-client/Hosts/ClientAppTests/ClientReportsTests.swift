@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientReportsTests: XCTestCase {
    private final class SlowReports: ClientReports {
        private(set) var sent: [(option: String?, comment: String?)] = []
        private var answers: [Subscriber<ClientReportStep, ReportContentError>] = []

        func send(_ message: MessageId, option: Data?, comment: String?) -> Signal<ClientReportStep, ReportContentError> {
            Signal { subscriber in
                self.sent.append((option.map { String(decoding: $0, as: UTF8.self) }, comment))
                self.answers.append(subscriber)
                return EmptyDisposable
            }
        }

        func answer(_ result: ClientReportStep, to index: Int? = nil) { answers[index ?? answers.count - 1].putNext(result) }
        func fail() { answers.last?.putError(.generic) }
    }

    private let title = "Report Message", thanks = "Telegram moderators will review your report. Thank you."

    private func open(_ sample: SampleApp) throws {
        XCTAssertEqual(sample.app.screens["chats"]?.send("open", [.string("chat-\(ClientSample.trip.toInt64())")]), true)
        try sample.settle("messages") { sample.app.screens["history"]?.count("rows") ?? 0 > 7 }
        let place = MessageId(peerId: ClientSample.trip, namespace: Namespaces.Message.Cloud, id: 1)
        let message = try XCTUnwrap(first(sample.account.postbox.transaction { $0.getMessage(place) }) ?? nil), history = try XCTUnwrap(sample.app.screens["history"])
        XCTAssertEqual(history.emitted?("drawnRow", [.int(Int(message.stableId)), "menu"]), true)
        try sample.pick("Report")
    }

    private func modal(_ sample: SampleApp) -> Screen? { sample.app.screens["modal"] }

    private func reasons(_ sample: SampleApp, _ first: String) throws { try sample.settle(first) { sample.shows(first) } }

    private func toast(_ sample: SampleApp) -> String { sample.app.window?.value("toast").asString ?? "" }

    private func options(_ names: String...) -> ClientReportStep { .options(title: "What is wrong?", names.map { ClientReportOption(id: Data($0.utf8), text: $0) }) }

    private func slow(_ sample: SampleApp) throws -> SlowReports {
        let reports = SlowReports()
        try XCTUnwrap(sample.app.main?.pages.account).reports = reports
        return reports
    }

    func testAReasonBehindAnotherReportsTheMessage() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try open(sample)
        try reasons(sample, "Violence")
        try sample.settle("title") { sample.sheet == self.title }
        XCTAssertTrue(sample.shows("WHAT IS WRONG WITH THIS MESSAGE?"))
        try sample.tap("Fake account")
        try reasons(sample, "It pretends to be a company")
        try sample.settle("nested title") { sample.sheet == "Fake account" }
        try sample.tap("modal-close")
        try reasons(sample, "Violence")
        try sample.tap("Fake account")
        try reasons(sample, "It pretends to be me")
        try sample.tap("It pretends to be me")
        try sample.settle("thanks") { self.toast(sample) == self.thanks }
        XCTAssertNil(modal(sample))
    }

    func testACommentIsAskedForAndSentOnce() throws {
        let sample = try SampleApp(self, opensSettings: false), reports = try slow(sample)
        try open(sample)
        try sample.settle("request") { reports.sent.count == 1 }
        reports.answer(options("Spam", "Other"))
        try reasons(sample, "Other")
        try sample.tap("Other")
        try sample.settle("choice") { reports.sent.count == 2 }
        reports.answer(.comment(optional: false, id: Data("details".utf8)))
        try sample.settle("comment page") { self.modal(sample)?.value("page").fields?["kind"] == "comment" && self.modal(sample)?.editing == true }
        try sample.tap("send")
        sample.draw(5)
        XCTAssertEqual(reports.sent.count, 2)
        sample.type("Sells fake tickets")
        try sample.tap("send")
        try sample.settle("sheets closed") { self.modal(sample) == nil && reports.sent.count == 3 }
        XCTAssertEqual(reports.sent.map(\.option), [nil, "Other", "details"])
        XCTAssertEqual(reports.sent.map(\.comment), [nil, nil, "Sells fake tickets"])
        XCTAssertEqual(toast(sample), "")
        reports.answer(.sent)
        try sample.settle("thanks") { self.toast(sample) == self.thanks }
    }

    func testALateAnswerOpensNothing() throws {
        let sample = try SampleApp(self, opensSettings: false), reports = try slow(sample)
        try open(sample)
        try sample.settle("request") { reports.sent.count == 1 }
        reports.answer(options("Spam"))
        try reasons(sample, "Spam")
        try sample.tap("Spam")
        try sample.settle("choice") { reports.sent.count == 2 }
        try sample.tap("modal-close")
        try sample.settle("closed") { self.modal(sample) == nil }
        reports.answer(options("More"))
        sample.draw(10)
        XCTAssertNil(modal(sample))
        XCTAssertEqual([sample.dialog, toast(sample)], ["", ""])
        XCTAssertNotNil(sample.history)
    }

    func testASecondReportDoesNotCancelTheFirst() throws {
        let sample = try SampleApp(self, opensSettings: false), reports = try slow(sample)
        try open(sample)
        try sample.settle("request") { reports.sent.count == 1 }
        reports.answer(.options(title: "", [ClientReportOption(id: Data("other".utf8), text: "Other")]))
        try reasons(sample, "Other")
        try sample.tap("Other")
        try sample.settle("choice") { reports.sent.count == 2 }
        reports.answer(.comment(optional: true, id: Data("details".utf8)))
        try sample.settle("comment page") { self.modal(sample)?.value("page").fields?["kind"] == "comment" }
        try sample.tap("send")
        try sample.settle("optional comment") { self.modal(sample) == nil && reports.sent.count == 3 }
        XCTAssertEqual(reports.sent.last?.comment, "")
        try open(sample)
        try sample.settle("second report") { reports.sent.count == 4 }
        reports.answer(.sent, to: 2)
        try sample.settle("thanks for the first") { self.toast(sample) == self.thanks }
        reports.answer(options("Spam"))
        try reasons(sample, "Spam")
    }

    func testTheFirstAnswerOpensNothingInAnotherChat() throws {
        let sample = try SampleApp(self, opensSettings: false), reports = try slow(sample)
        try open(sample)
        try sample.settle("request") { reports.sent.count == 1 }
        let asked = sample.history
        XCTAssertEqual(sample.app.screens["chats"]?.send("open", [.string("chat-\(SamplePeers.id(1).toInt64())")]), true)
        try sample.settle("another chat") { sample.history != nil && sample.history !== asked }
        reports.answer(options("Spam"))
        sample.draw(10)
        XCTAssertNil(modal(sample))
    }

    func testTheFirstAnswerLeavesAnotherSheetOpen() throws {
        let sample = try SampleApp(self, opensSettings: false), reports = try slow(sample)
        try open(sample)
        try sample.settle("request") { reports.sent.count == 1 }
        sample.app.main?.pages.show("contacts.add")
        try sample.settle("another sheet") { self.modal(sample) != nil }
        let sheet = modal(sample)
        reports.answer(options("Spam"))
        sample.draw(10)
        XCTAssertTrue(modal(sample) === sheet)
        XCTAssertFalse(sample.shows("Spam"))
    }

    func testAReportWithoutReasonsIsThankedAtOnce() throws {
        let sample = try SampleApp(self, opensSettings: false), reports = try slow(sample)
        try open(sample)
        try sample.settle("request") { reports.sent.count == 1 }
        reports.answer(.sent)
        try sample.settle("thanks") { self.toast(sample) == self.thanks }
        XCTAssertNil(modal(sample))
    }

    func testAFailureIsNamed() throws {
        let sample = try SampleApp(self, opensSettings: false), reports = try slow(sample), unknown = sample.app.strings.localized("UnknownError")
        try open(sample)
        try sample.settle("request") { reports.sent.count == 1 }
        reports.fail()
        try sample.settle("first failure") { sample.dialog == unknown }
        try sample.tap("dialog-ok")
        XCTAssertNil(modal(sample))
        try open(sample)
        try sample.settle("request") { reports.sent.count == 2 }
        reports.answer(options("Spam"))
        try reasons(sample, "Spam")
        try sample.tap("Spam")
        try sample.settle("choice") { reports.sent.count == 3 }
        reports.fail()
        try sample.settle("second failure") { sample.dialog == unknown }
        XCTAssertNil(modal(sample))
    }

    func testOnlyMessagesOfOthersInGroupsChannelsAndBotsAreOffered() {
        let own = SamplePeers.id(1), person = SamplePeers.user(2), bot = SamplePeers.user(3, isBot: true), group = SamplePeers.group(4, members: 5), channel = SamplePeers.channel(5)
        func allows(_ peer: Peer, by author: Peer, _ flags: MessageFlags = [.Incoming], _ space: Int32 = Namespaces.Message.Cloud) -> Bool {
            let message = SamplePeers.service(.historyCleared, in: peer, by: author).withUpdatedFlags(flags)
            return ClientReportRules.allows(message.withUpdatedId(id: MessageId(peerId: peer.id, namespace: space, id: 1)), peer, account: own)
        }
        XCTAssertTrue(allows(group, by: person))
        XCTAssertTrue(allows(channel, by: channel))
        XCTAssertTrue(allows(bot, by: bot))
        XCTAssertFalse(allows(person, by: person))
        XCTAssertFalse(allows(group, by: SamplePeers.user(1)))
        XCTAssertFalse(allows(group, by: person, []))
        XCTAssertFalse(allows(group, by: person, [.Incoming, .Failed]))
        XCTAssertFalse(allows(group, by: person, [.Incoming], Namespaces.Message.Local))
        XCTAssertFalse(allows(group, by: person, [.Incoming], Namespaces.Message.ScheduledCloud))
    }
}
