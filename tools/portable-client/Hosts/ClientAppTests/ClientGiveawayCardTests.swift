@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientGiveawayCardTests: XCTestCase {
    private let diary = ClientSampleChannels.diary, club = ClientSampleChannels.club

    private func giveaway(_ prize: TelegramMediaGiveaway.Prize = .premium(months: 6), new: Bool = false, countries: [String] = [], extra: String? = nil) -> TelegramMediaGiveaway {
        TelegramMediaGiveaway(flags: new ? [.onlyNewSubscribers] : [], channelPeerIds: [diary.id, club.id], countries: countries, quantity: 3, prize: prize, untilDate: 1_800_000_000, prizeDescription: extra)
    }

    private func results(_ prize: TelegramMediaGiveawayResults.Prize) -> TelegramMediaGiveawayResults {
        TelegramMediaGiveawayResults(flags: [], launchMessageId: MessageId(peerId: diary.id, namespace: Namespaces.Message.Cloud, id: 28), additionalChannelsCount: 0, winnersPeerIds: [ClientSampleChannels.flyers[0].id], winnersCount: 2,
                                     unclaimedCount: 0, prize: prize, untilDate: 1_800_000_000, prizeDescription: nil)
    }

    private func bubble(_ sample: SampleApp, width: CGFloat = 592) throws -> ClientBubble {
        let labels = try SamplePeers.labels(), pictures = ClientPictures(sample.account)
        return ClientBubble(screen: try XCTUnwrap(sample.app.screens["chats"]), labels: labels, account: sample.account.peerId, width: width,
                            media: ClientMedia(sample.account, engine: TelegramEngine(account: sample.account), pictures: pictures), avatars: ClientAvatars(labels, pictures: pictures))
    }

    private func message(_ media: Media) -> Message {
        SamplePeers.service(.historyScreenshot, in: diary, by: diary, with: [club, ClientSampleChannels.flyers[0]]).withUpdatedMedia([media])
    }

    private func card(_ media: Media, _ bubble: ClientBubble, incoming: Bool = true, limit: CGFloat = 480) throws -> ClientGiveawayCard {
        try XCTUnwrap(ClientGiveawayCard(message(media), screen: bubble.screen, labels: bubble.labels, avatars: bubble.avatars, incoming: incoming, limit: limit))
    }

    private func words(_ card: ClientGiveawayCard) -> String {
        card.texts.sorted { ($0.origin.y, $0.origin.x) < ($1.origin.y, $1.origin.x) }.flatMap { $0.spans.asList ?? [] }.compactMap { $0.fields?["text"]?.asString }.joined().filter { $0 != " " }
    }

    func testAGiveawayTellsItsPrizeAndConditions() throws {
        let sample = try SampleApp(self), bubble = try bubble(sample)
        let premium = words(try card(giveaway(new: true, countries: ["DE", "BR"], extra: "kites"), bubble))
        for part in ["X3", "Giveaway Prizes", "3 kites", "with", "3 Telegram Premium Subscriptions", "6 months", "who join this channel after", "🇩🇪Germany and 🇧🇷Brazil", "Winners Selection Date", "Jan 15, 2027", "LEARN MORE"] {
            XCTAssertTrue(premium.contains(part.filter { $0 != " " }), "\(part) in \(premium)")
        }
        let stars = words(try card(giveaway(.stars(amount: 2500)), bubble))
        for part in ["2500", "2500 Stars will be distributed", "among 3 winners.", "All subscribers of this channel:"] { XCTAssertTrue(stars.contains(part.filter { $0 != " " }), "\(part) in \(stars)") }
        XCTAssertFalse((premium + stars).contains("**"))
    }

    func testResultsNameTheWinnersAndLinkToTheGiveaway() throws {
        let sample = try SampleApp(self), bubble = try bubble(sample), card = try card(results(.stars(amount: 1500)), bubble), text = words(card)
        for part in ["1500", "Winners Selected!", "All winners received a total of 1500 Stars."] { XCTAssertTrue(text.contains(part.filter { $0 != " " }), "\(part) in \(text)") }
        XCTAssertNil(card.button)
        let links = card.texts.flatMap { $0.spans.asList ?? [] }.compactMap(\.fields).filter { $0["link"] != nil }
        XCTAssertEqual(links.map { $0["text"] }, ["Giveaway"])
        XCTAssertEqual(links.first?["link"]?.asString, "message:\(diary.id.toInt64()):28")
    }

    func testResultsHideTheReplyToTheGiveaway() throws {
        let sample = try SampleApp(self), bubble = try bubble(sample), plain = message(results(.premium(months: 3)))
        let reply = ReplyMessageAttribute(messageId: MessageId(peerId: diary.id, namespace: Namespaces.Message.Cloud, id: 7), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        let answer = plain.withUpdatedAttributes([reply])
        func fields(_ message: Message) -> [String: Value]? {
            bubble.row(MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false)), previous: nil, next: nil).data.fields
        }
        XCTAssertNil(fields(answer)?["reply"])
        XCTAssertNotNil(fields(answer.withUpdatedMedia([giveaway()]))?["reply"])
        let card = try XCTUnwrap(ClientGiveawayCard(answer, screen: bubble.screen, labels: bubble.labels, avatars: bubble.avatars, incoming: true, limit: 480))
        XCTAssertTrue(card.texts.flatMap { $0.spans.asList ?? [] }.contains { $0.fields?["link"]?.asString == "message:\(diary.id.toInt64()):7" })
    }

    func testTheRowOffersItsPeersAndLearnMore() throws {
        let sample = try SampleApp(self), bubble = try bubble(sample)
        func titles(_ media: Media) -> [String] {
            let row = bubble.row(MessageHistoryEntry(message: message(media), isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false)), previous: nil, next: nil)
            XCTAssertEqual(row.regions.count, row.actions.count)
            return row.actions.map(\.title)
        }
        XCTAssertEqual(titles(giveaway()), ["Cloud Diary", "Kite Club", "LEARN MORE"])
        XCTAssertEqual(titles(results(.premium(months: 12))), ["Kite Flyer 1"])
    }

    private func press(_ title: String, _ sample: SampleApp) throws {
        let place = MessageId(peerId: diary.id, namespace: Namespaces.Message.Cloud, id: 30), history = try XCTUnwrap(sample.app.screens["history"])
        let found = first(sample.account.postbox.transaction { $0.getMessage(place) }) ?? nil, key = Int(try XCTUnwrap(found).stableId)
        let titles = try XCTUnwrap(history.value("ix").fields?[String(key)]?.fields?["aa"]?.asList)
        XCTAssertEqual(history.emitted?("drawnRow", [.int(key), "action", .int(try XCTUnwrap(titles.firstIndex(of: .string(title)), "\(titles)"))]), true)
    }

    func testLearnMoreHasTheTextOfTheAppForEveryState() throws {
        let sample = try SampleApp(self), menus = sample.app.main?.menus
        func dialog(_ info: PremiumGiveawayInfo) throws -> ClientDialog {
            try XCTUnwrap(ClientGiveawayCard.dialog(menus?.value("chat.giveaway.presentation", "format", ClientGiveawayCard.facts(info, giveaway(), peer: "Cloud Diary"), slot: "output")))
        }
        func ended(_ status: PremiumGiveawayInfo.ResultStatus) -> PremiumGiveawayInfo { .finished(status: status, startDate: 1_700_000_000, finishDate: 1_800_000_000, winnersCount: 3, activatedCount: 2) }
        let states: [(PremiumGiveawayInfo, String, String, String)] = [
            (.ongoing(startDate: 1_700_000_000, status: .participating), "About This Giveaway", "You are participating in this giveaway", "OK"),
            (.ongoing(startDate: 1_700_000_000, status: .notQualified), "About This Giveaway", "To take part in this giveaway please join the channel Cloud Diary", "OK"),
            (.ongoing(startDate: 1_700_000_000, status: .almostOver), "About This Giveaway", "The giveaway is almost over.", "OK"),
            (.ongoing(startDate: 1_700_000_000, status: .notAllowed(.joinedTooEarly(1_690_000_000))), "About This Giveaway", "because you joined this channel on Jul 22, 2023", "OK"),
            (.ongoing(startDate: 1_700_000_000, status: .notAllowed(.channelAdmin(diary.id))), "About This Giveaway", "because you are an admin", "OK"),
            (.ongoing(startDate: 1_700_000_000, status: .notAllowed(.disallowedCountry("NO"))), "About This Giveaway", "because your country is not included", "OK"),
            (ended(.notWon), "Giveaway Ended", "You didn't win a prize", "OK"), (ended(.refunded), "Giveaway Ended", "refunding the payment", "OK"),
            (ended(.wonPremium(slug: "gift")), "Giveaway Ended", "You won a prize", "View My Prize"), (ended(.wonStars(stars: 5)), "Giveaway Ended", "You won a prize", "View My Prize"),
        ]
        for (info, title, text, ok) in states {
            let dialog = try dialog(info)
            XCTAssertEqual([dialog.title, dialog.ok], [title, ok])
            XCTAssertTrue(dialog.text.contains(text), "\(text) in \(dialog.text)")
            XCTAssertFalse(dialog.text.contains("**"))
            XCTAssertEqual(dialog.single, ok == "OK")
        }
    }

    func testClicksOpenTheChannelTheGiveawayAndLearnMore() throws {
        let sample = try SampleApp(self, opensSettings: false)
        sample.app.main?.open(diary.id)
        try sample.settle("card") { sample.shows("LEARN MORE") }
        try press("LEARN MORE", sample)
        try sample.settle("dialog") { sample.dialog.contains("You are participating in this giveaway") }
        try sample.tap("dialog-ok")
        XCTAssertEqual(sample.dialog, "")
        let history = try XCTUnwrap(sample.app.screens["history"])
        history.opened?("message:\(diary.id.toInt64()):28")
        func lit() -> [String] { history.value("ix").fields?.filter { $0.value.fields?["mh"] != nil }.map(\.key) ?? [] }
        try sample.settle("the giveaway") { !lit().isEmpty }
        try press("Kite Club", sample)
        try sample.settle("the other channel") { sample.app.main?.history?.peerId == club.id }
    }

    func testAFailedRequestSaysSoAndALateAnswerStaysSilent() throws {
        let sample = try SampleApp(self, opensSettings: false), main = try XCTUnwrap(sample.app.main), answer = Promise<PremiumGiveawayInfo?>()
        main.open(diary.id)
        try sample.settle("card") { sample.shows("LEARN MORE") }
        main.giveawayInfo = { _ in .single(nil) }
        try press("LEARN MORE", sample)
        try sample.settle("error") { sample.dialog == sample.app.strings.localized("UnknownError") }
        try sample.tap("dialog-ok")
        main.giveawayInfo = { _ in answer.get() }
        try press("LEARN MORE", sample)
        sample.draw(3)
        XCTAssertEqual(sample.dialog, "")
        main.open(club.id)
        try sample.settle("another chat") { main.history?.peerId == club.id }
        answer.set(.single(.ongoing(startDate: 1_700_000_000, status: .participating)))
        sample.draw(10)
        XCTAssertEqual(sample.dialog, "")
    }

    func testAWonPrizeIsNotRedeemedHere() throws {
        let sample = try SampleApp(self, opensSettings: false), main = try XCTUnwrap(sample.app.main)
        main.open(diary.id)
        try sample.settle("card") { sample.shows("LEARN MORE") }
        main.giveawayInfo = { _ in .single(.finished(status: .wonPremium(slug: "gift"), startDate: 1_700_000_000, finishDate: 1_800_000_000, winnersCount: 3, activatedCount: nil)) }
        try press("LEARN MORE", sample)
        try sample.settle("prize") { sample.dialog.contains("You won a prize") }
        try sample.tap("dialog-ok")
        try sample.settle("notice") { sample.dialog == "Unavailable" }
    }
}
