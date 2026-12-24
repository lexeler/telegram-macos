@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientBotRequestsTests: XCTestCase {
    private final class Server: ClientBotActions, LoomLoginRequests {
        var answer: (String?) -> Signal<MessageActionCallbackResult, MessageActionCallbackError> = { _ in .never() }
        var prompt: Signal<MessageActionUrlAuthResult, NoError> = .never()
        var accepted: Signal<MessageActionUrlAuthResult, MessageActionUrlAuthError> = .single(.accepted(url: "https://t.me/mira"))
        var refusesPeers = false
        private(set) var passwords: [String?] = []
        private(set) var shared: [[Int64]] = []
        private(set) var logins: [String] = []

        func call(_ message: MessageId, isGame: Bool, password: String?, data: MemoryBuffer?) -> Signal<MessageActionCallbackResult, MessageActionCallbackError> {
            passwords.append(password)
            return answer(password)
        }

        func share(_ peers: [PeerId], with message: MessageId, button: Int32) -> Signal<Void, SendBotRequestedPeerError> {
            shared.append([Int64(message.id), Int64(button)] + peers.map { $0.id._internalGetInt64Value() })
            return refusesPeers ? .fail(.generic) : .single(())
        }

        func login(_ message: MessageId, button: Int32) -> any LoomLoginRequests { self }
        func requestLogin() -> Signal<MessageActionUrlAuthResult, NoError> { prompt }
        func checkLogin(code: String) -> Signal<Bool, NoError>? { nil }
        func declineLogin() {}

        func acceptLogin(write: Bool, phone: Bool, code: String?) -> Signal<MessageActionUrlAuthResult, MessageActionUrlAuthError> {
            logins.append("write \(write), phone \(phone)")
            return accepted
        }

        func ask(_ flags: MessageActionUrlAuthResult.Flags = []) { prompt = .single(Self.question(flags)) }
        static func question(_ flags: MessageActionUrlAuthResult.Flags = []) -> MessageActionUrlAuthResult { .request(domain: "example.org", bot: ClientSample.guide, clientData: nil, flags: flags, matchCodes: nil, userIdHint: nil) }
    }

    private let server = Server()

    private func opened(_ options: String...) throws -> SampleApp {
        let sample = try SampleApp(self, options, opensSettings: false)
        sample.app.main?.bots.actions = server
        try show(ClientSample.trip, sample)
        return sample
    }

    private func show(_ peer: PeerId, _ sample: SampleApp) throws {
        sample.app.main?.open(peer)
        try sample.settle("chat") { sample.history?.peerId == peer && sample.app.screens["history"]?.count("rows") ?? 0 > 0 }
    }

    private func press(_ title: String, _ sample: SampleApp) throws {
        let ids = [7, 8].map { MessageId(peerId: ClientSample.trip, namespace: Namespaces.Message.Cloud, id: $0) }
        let messages = try XCTUnwrap(first(sample.account.postbox.transaction { transaction in ids.compactMap(transaction.getMessage) }))
        for message in messages {
            let buttons = message.attributes.lazy.compactMap { $0 as? ReplyMarkupMessageAttribute }.flatMap(\.rows).flatMap(\.buttons)
            if let button = buttons.first(where: { $0.title == title }), let history = sample.history { return sample.app.main?.history(history, press: button, in: message) ?? () }
        }
        throw Failure("no button \(title)")
    }

    private func modal(_ sample: SampleApp) -> Screen? { sample.app.screens["modal"] }

    private func toast(_ sample: SampleApp) -> String { sample.app.window?.value("toast").asString ?? "" }

    private func enter(_ text: String, _ sample: SampleApp) throws {
        try sample.settle("focused field") { modal(sample)?.editing == true }
        sample.type(text)
        sample.press("enter")
    }

    private func offered(_ sample: SampleApp) -> [Value] { modal(sample)?.value("list").fields?["items"]?.asList ?? [] }

    func testAWrongPasswordIsAskedAgainAndNoneIsKept() throws {
        var logged: [String] = []
        Log.record = { logged.append($0) }
        defer { (Log.record, Log.verbose) = (nil, false) }
        let sample = try opened("--verbose"), secret = "typed-secret-2"
        server.answer = { $0 == secret ? .single(.toast("Booked")) : .fail(.invalidPassword) }
        try press("Change the booking", sample)
        try sample.settle("question") { sample.sheet == "Two-Step Verification" }
        XCTAssertTrue(sample.texts().contains("Please enter your 2-Step verification password to complete this action."))
        try enter("guess", sample)
        try sample.settle("refusal") { sample.shows("Invalid password. Please try again") }
        XCTAssertEqual(modal(sample)?.value("valueLength"), 5)
        try enter(secret, sample)
        try sample.settle("answer") { toast(sample) == "Booked" && modal(sample) == nil }
        XCTAssertEqual(server.passwords, [nil, "guess", secret])
        XCTAssertFalse(logged.isEmpty)
        XCTAssertFalse(logged.contains { $0.contains(secret) })
        XCTAssertEqual(try sample.written().filter { $0.data.range(of: Data(secret.utf8)) != nil }.map(\.name), [])
    }

    func testMissingAndFreshProtectionIsExplained() throws {
        let sample = try opened()
        for (error, third) in [(.twoStepAuthTooFresh(60), ""), (.authSessionTooFresh(60), ""), (.twoStepAuthMissing, "Enable 2-Step Verification.")] as [(MessageActionCallbackError, String)] {
            server.answer = { _ in .fail(error) }
            try press("Change the booking", sample)
            try sample.settle("reason") { sample.dialog.hasPrefix("Ownership transfers are only available if:") }
            XCTAssertEqual(sample.app.window?.value("dialog").fields?["third"], .string(third))
            try sample.tap(third.isEmpty ? "dialog-ok" : third)
        }
        try sample.settle("two-step page") { sample.title == "Two-Step Verification" && sample.page != nil }
        XCTAssertEqual(server.passwords, [nil, nil, nil])
    }

    func testOtherRefusalsOnlySayThatTheBotDidNotAnswer() throws {
        let sample = try opened(), silent = sample.app.strings.localized("BotsActions.AnswerTimedOut")
        for (title, error) in [("Check in", .invalidPassword), ("Check in", .twoStepAuthMissing), ("Change the booking", .generic)] as [(String, MessageActionCallbackError)] {
            server.answer = { _ in .fail(error) }
            sample.app.show(["toast": ""])
            try press(title, sample)
            try sample.settle("toast") { toast(sample) == silent }
            XCTAssertNil(modal(sample))
            XCTAssertEqual(sample.dialog, "")
        }
    }

    func testUsersAreChosenUpToTheLimitAndSentOnce() throws {
        let sample = try opened()
        try press("Choose the crew", sample)
        try sample.settle("people") { sample.sheet == "Choose Users" && offered(sample).count >= 5 }
        XCTAssertFalse(offered(sample).contains { $0.fields?["title"] == "Trip Guide" || $0.fields?["title"] == "Lake Weekend" })
        for person in [2, 3, 4, 5] as [Int64] { try sample.tap(String(SamplePeers.id(person).toInt64())) }
        try sample.settle("limit") { sample.dialog == sample.app.strings.formatted("SelectPeers.LimitReached", ["3"]) }
        try sample.tap("dialog-ok")
        for _ in 0 ..< 2 { _ = sample.app.window?.emitted?("modalPrimary", []) }
        try sample.settle("closed") { modal(sample) == nil }
        sample.draw(3)
        XCTAssertEqual(server.shared, [[8, 1, 2, 3, 4]])
    }

    func testABotBecomesAnAdminOnlyAfterAYes() throws {
        let sample = try opened(), club = Value.string(String(ClientSampleChannels.club.id.toInt64()))
        server.refusesPeers = true
        try press("Choose a group", sample)
        try sample.settle("groups") { sample.sheet == "Choose a Group" && !offered(sample).isEmpty }
        XCTAssertEqual(offered(sample).map { $0.fields?["peerId"] }, [club])
        for answer in ["dialog-cancel", "dialog-ok"] {
            XCTAssertEqual(server.shared, [])
            for _ in 0 ..< 2 { _ = modal(sample)?.send("open", [club]) }
            try sample.settle("question") { sample.dialog == "Are you sure you want to add the bot as an admin in Kite Club?\n\nPin Messages" }
            try sample.tap(answer)
            try sample.settle("one question") { sample.dialog.isEmpty }
        }
        try sample.settle("refusal") { toast(sample) == sample.app.strings.localized("UnknownError") && modal(sample) == nil }
        XCTAssertEqual(server.shared, [[8, 2, 9]])
    }

    func testABotJoinsAGroupOnlyAfterAYes() throws {
        let sample = try opened(), message = MessageId(peerId: ClientSample.trip, namespace: Namespaces.Message.Cloud, id: 8)
        sample.app.main?.bots.choose(.group(.init(isCreator: false, hasUsername: nil, isForum: nil, botParticipant: true, userAdminRights: nil, botAdminRights: nil)), limit: 1, for: message, button: 4)
        try sample.settle("groups") { sample.sheet == "Choose a Group" && !offered(sample).isEmpty }
        for answer in ["dialog-cancel", "dialog-ok"] {
            XCTAssertEqual(server.shared, [])
            try sample.tap(String(ClientSampleChannels.club.id.toInt64()))
            try sample.settle("question") { sample.dialog == "Add the bot to \"Kite Club\"?" }
            try sample.tap(answer)
        }
        try sample.settle("closed") { modal(sample) == nil }
        XCTAssertEqual(server.shared, [[8, 4, 9]])
    }

    func testAChoiceWithoutTheBotIsSentWithAPress() throws {
        let sample = try opened(), message = MessageId(peerId: ClientSample.trip, namespace: Namespaces.Message.Cloud, id: 8)
        sample.app.main?.bots.choose(.channel(.init(isCreator: true, hasUsername: nil, userAdminRights: nil, botAdminRights: nil)), limit: 1, for: message, button: 5)
        try sample.settle("channels") { sample.sheet == "Choose a Channel" && !offered(sample).isEmpty }
        try sample.tap(String(ClientSampleChannels.diary.id.toInt64()))
        try sample.settle("closed") { modal(sample) == nil }
        XCTAssertEqual(server.shared, [[8, 5, 10]])
        XCTAssertEqual(sample.dialog, "")
    }

    func testRequirementsAreShownWhenNothingFits() throws {
        let sample = try opened()
        try press("Choose my forum", sample)
        try sample.settle("requirements") { offered(sample).first?.fields?["kind"] == "botRequestEmpty" }
        XCTAssertEqual(offered(sample).first?.fields?["requirements"]?.fields?["isForum"], true)
        try sample.tap("modal-close")
        try press("Choose a group", sample)
        try sample.settle("groups") { !offered(sample).isEmpty }
        try enter("nobody", sample)
        try sample.settle("empty search") { offered(sample).map { $0.fields?["kind"] } == ["requirements", "searchEmpty"] }
        XCTAssertEqual(offered(sample).first?.fields?["requirements"]?.fields?["adminRights"], ["Invite Users via Link", "Pin Messages"])
        try sample.tap("modal-close")
        XCTAssertEqual(server.shared, [])
    }

    func testLoginOpensTheSiteOnlyAfterAYesAndSendsTheChoiceToWrite() throws {
        let sample = try opened()
        for (flags, allows) in [([], nil), (.requestWriteAccess, false), (.requestWriteAccess, true)] as [(MessageActionUrlAuthResult.Flags, Bool?)] {
            server.ask(flags)
            try show(ClientSample.trip, sample)
            let before = server.logins
            try press("Log in to the site", sample)
            try sample.settle("question") { sample.shows("login") && modal(sample)?.value("accounts") != .null }
            XCTAssertEqual(sample.shows("allowMessages"), allows != nil)
            if allows == true { try sample.tap("allowMessages") }
            sample.draw(3)
            XCTAssertEqual(server.logins, before)
            XCTAssertFalse(sample.texts().contains { $0.contains("t.me/mira") })
            try sample.tap("login")
            try sample.settle("site") { sample.history?.peerId == SamplePeers.id(2) && modal(sample) == nil }
            XCTAssertEqual(server.logins, before + ["write \(allows == true), phone false"])
        }
    }

    func testARefusedLoginOpensNothing() throws {
        let sample = try opened()
        server.ask(.requestWriteAccess)
        try press("Log in to the site", sample)
        try sample.tap("cancel")
        try sample.settle("closed") { modal(sample) == nil }
        XCTAssertEqual(server.logins, [])
        for answer in [.fail(.generic), .single(.default)] as [Signal<MessageActionUrlAuthResult, MessageActionUrlAuthError>] {
            server.accepted = answer
            try press("Log in to the site", sample)
            try sample.settle("question") { sample.shows("login") && modal(sample)?.value("accounts") != .null }
            try sample.tap("login")
            try sample.settle("failure") { sample.dialog == sample.app.strings.formatted("LoginWidget.TryAgain", ["example.org"]) }
            try sample.tap("dialog-ok")
        }
        XCTAssertEqual(sample.history?.peerId, ClientSample.trip)
    }

    func testThePhoneIsSharedOnlyAfterAYes() throws {
        let sample = try opened()
        server.accepted = .single(.accepted(url: nil))
        server.ask(.requestPhoneNumber)
        try press("Log in to the site", sample)
        try sample.settle("question") { sample.shows("login") && modal(sample)?.value("accounts") != .null }
        func ask() throws {
            try sample.tap("login")
            try sample.settle("phone") { sample.dialog.contains("example.org") && sample.dialog.contains("555") }
        }
        try ask()
        _ = sample.app.window?.send("escape")
        try sample.settle("the question again") { sample.dialog.isEmpty && modal(sample)?.value("askingPhone") == false }
        XCTAssertEqual(server.logins, [])
        try ask()
        try sample.tap("dialog-cancel")
        try sample.settle("without a phone") { sample.dialog == sample.app.strings.formatted("LoginWidget.LoggedInNoPhone", ["example.org"]) }
        try sample.tap("dialog-ok")
        try press("Log in to the site", sample)
        try sample.settle("question") { sample.shows("login") && modal(sample)?.value("accounts") != .null }
        try ask()
        try sample.tap("dialog-ok")
        try sample.settle("with a phone") { server.logins.count == 2 }
        XCTAssertEqual(server.logins, ["write false, phone false", "write false, phone true"])
    }

    func testAKnownSiteOpensAtOnceAndAPlainLinkAsks() throws {
        var logged: [String] = []
        Log.record = { logged.append($0) }
        defer { (Log.record, Log.verbose) = (nil, false) }
        let sample = try opened("--verbose")
        server.prompt = .single(.default)
        try press("Log in to the site", sample)
        try sample.settle("question") { sample.dialog == "https://example.org/cabin" }
        try sample.tap("dialog-cancel")
        XCTAssertEqual(sample.history?.peerId, ClientSample.trip)
        server.prompt = .single(.accepted(url: "https://t.me/mira?login=site-secret-3"))
        try press("Log in to the site", sample)
        try sample.settle("site") { sample.history?.peerId == SamplePeers.id(2) }
        XCTAssertEqual(sample.dialog, "")
        XCTAssertFalse(logged.isEmpty)
        XCTAssertFalse(logged.contains { $0.contains("site-secret-3") })
    }

    func testAnswersAfterLeavingTheChatAreDropped() throws {
        let sample = try opened(), prompt = Promise<MessageActionUrlAuthResult>(), refusal = Promise<Void>()
        server.prompt = prompt.get()
        server.answer = { _ in refusal.get() |> castError(MessageActionCallbackError.self) |> mapToSignal { _ in .fail(.invalidPassword) } }
        for title in ["Log in to the site", "Change the booking"] {
            try show(ClientSample.trip, sample)
            try press(title, sample)
            try show(SamplePeers.id(2), sample)
        }
        prompt.set(.single(Server.question()))
        refusal.set(.single(()))
        sample.draw(5)
        XCTAssertNil(modal(sample))
        XCTAssertEqual([sample.dialog, toast(sample)], ["", ""])
    }
}
