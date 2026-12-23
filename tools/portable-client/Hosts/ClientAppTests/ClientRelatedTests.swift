@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientRelatedTests: SampleProfileTests {
    private final class SlowGroups: ClientCommonGroupsList {
        let shown = Promise(ClientCommonGroups(peers: [], isLoading: true))
        private(set) var asked = 0

        var state: Signal<ClientCommonGroups, NoError> { shown.get() }

        func more() { asked += 1 }
    }

    private final class Peers: ClientRelatedPeers {
        let groups = SlowGroups()
        private(set) var opened = 0
        let channels = Promise<[ClientSimilarChannel]>([])
        let offered = Promise(ClientSimilarOffer(limit: 100))

        var offer: Signal<ClientSimilarOffer, NoError> { offered.get() }

        func commonGroups(_ id: PeerId) -> any ClientCommonGroupsList {
            opened += 1
            return groups
        }

        func similarChannels(_ id: PeerId) -> Signal<[ClientSimilarChannel], NoError> { channels.get() }
    }

    private let mira = ClientSample.people[0].peer.id, diary = ClientSampleChannels.diary.id

    private func tabs(_ page: Screen) -> [String] { page.value("tabs").asList?.compactMap(\.asString) ?? [] }
    private func rows(_ page: Screen) -> [[String: Value]] { page.value("related").fields?["rows"]?.asList?.map { $0.fields?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:] } ?? [] }
    private func pick(_ tab: String, _ page: Screen) throws { page.send("select", [.int(try XCTUnwrap(tabs(page).firstIndex(of: tab)))]) }

    private func open(_ id: PeerId, _ tab: String, _ run: SampleProfile) throws -> Screen {
        let page = try run.open(id)
        XCTAssertTrue(run.wait { tabs(page).last == tab }, "\(tabs(page))")
        try pick(tab, page)
        XCTAssertTrue(run.wait { page.value("tab") == .string(tab) && !rows(page).isEmpty })
        return page
    }

    private func slow(_ id: PeerId, _ run: SampleProfile) throws -> (peers: Peers, page: Screen) {
        let peers = Peers()
        _ = try run.open(id)
        run.backend?.related = peers
        run.pages?.profile(id)
        return (peers, try XCTUnwrap(run.page))
    }

    func testOnlyOtherPeopleWithSharedGroupsAndChannelsWithRecommendationsHaveATab() {
        let own = SamplePeers.id(5), group = SamplePeers.id(5, Namespaces.Peer.CloudGroup), channel = SamplePeers.id(5, Namespaces.Peer.CloudChannel), secret = SamplePeers.id(1, Namespaces.Peer.SecretChat)
        func kinds(_ id: PeerId, _ groups: Int32, _ channels: Int) -> [String] { ClientRelated.kinds(id, account: own, groups: groups, channels: channels) }
        XCTAssertEqual(kinds(mira, 1, 0), ["common"])
        XCTAssertEqual(kinds(mira, 0, 3), [])
        XCTAssertEqual(kinds(channel, 0, 1), ["similar"])
        XCTAssertEqual(kinds(channel, 4, 0), [])
        for id in [own, group, secret] { XCTAssertEqual(kinds(id, 4, 4), []) }
    }

    func testCommonGroupsLoadToTheEndWithoutRepeats() throws {
        let run = try sample(), page = try open(mira, "common", run)
        XCTAssertEqual(rows(page).first?["title"], "Kite Club")
        page.root.scrollOffset.y = page.root.maxScrollOffset
        XCTAssertTrue(run.wait { rows(page).count == ClientSampleChannels.circles.count })
        XCTAssertEqual(rows(page).map { $0["id"]?.asString }, ClientSampleChannels.circles.map { String($0.id.toInt64()) })
        page.root.scrollOffset.y = 0
    }

    func testTheNextPageWaitsForTheEndOfTheList() throws {
        let run = try sample(), (peers, page) = try slow(mira, run)
        XCTAssertTrue(run.wait { tabs(page).last == "common" })
        try pick("common", page)
        peers.groups.shown.set(.single(ClientCommonGroups(peers: ClientSampleChannels.circles, isLoading: true, hasMore: false)))
        XCTAssertTrue(run.wait { page.root.maxScrollOffset > 500 })
        peers.groups.shown.set(.single(ClientCommonGroups(peers: ClientSampleChannels.circles, hasMore: true)))
        XCTAssertFalse(run.wait(0.3) { peers.groups.asked != 0 })
        page.root.scrollOffset.y = page.root.maxScrollOffset
        XCTAssertTrue(run.wait { peers.groups.asked == 1 })
        page.root.scrollOffset.y = 0
    }

    func testCommonGroupsAreRequestedOnceAndOnlyForTheOpenTab() throws {
        let run = try sample(), friend = SamplePeers.id(4)
        let _ = run.account.postbox.transaction { $0.updatePeerCachedData(peerIds: [friend]) { ($1 as? CachedUserData ?? CachedUserData()).withUpdatedCommonGroupCount(1) } }.start()
        let (peers, page) = try slow(friend, run)
        XCTAssertTrue(run.wait { tabs(page) == ["media", "music", "voice", "common"] }, "\(tabs(page))")
        XCTAssertFalse(run.wait(0.2) { peers.opened != 0 })
        try pick("common", page)
        XCTAssertTrue(run.wait { peers.opened == 1 })
        page.send("appear")
        XCTAssertEqual(peers.groups.asked, 0)
        peers.groups.shown.set(.single(ClientCommonGroups(peers: [ClientSampleChannels.club], hasMore: true)))
        XCTAssertTrue(run.wait { peers.groups.asked == 1 })
        peers.groups.shown.set(.single(ClientCommonGroups(peers: [ClientSampleChannels.club], hasMore: false)))
        page.send("appear")
        XCTAssertFalse(run.wait(0.3) { peers.groups.asked != 1 || peers.opened != 1 })
    }

    func testSimilarChannelsComeAfterTheMediaAndShowTheirSubscribers() throws {
        let run = try sample(), page = try open(diary, "similar", run)
        XCTAssertEqual(tabs(page), ["members", "media", "files", "links", "voice", "similar"])
        XCTAssertEqual(rows(page).map { $0["title"] }, ["Rain Notes", "Tide Tables", "Slow Weather", "Window Seat"])
        XCTAssertEqual(rows(page).map { $0["markWidth"] }, [16, .null, .null, .null])
        XCTAssertEqual(rows(page).map { $0["trust"] }, ["Verified", "", "", ""])
        for text in ["48.2K Subscribers", "86 Subscribers"] { XCTAssertTrue(run.shows(text), text) }
    }

    func testTheLimitIsOfferedOnlyWithoutPremium() throws {
        let run = try sample(), (peers, page) = try slow(diary, run)
        XCTAssertTrue(run.wait { tabs(page).last == "voice" })
        XCTAssertFalse(run.wait(0.2) { tabs(page).contains("similar") })
        peers.channels.set(.single([ClientSimilarChannel(peer: ClientSampleChannels.similar[0], subscribers: 7)]))
        XCTAssertTrue(run.wait { tabs(page).last == "similar" })
        XCTAssertFalse(run.shows("premium"))
        try pick("similar", page)
        XCTAssertTrue(run.wait { run.shows("premium") })
        XCTAssertEqual(page.value("related").fields?["limit"], 100)
        XCTAssertEqual(page.emitted?("premium", []), true)
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("UserInfo.Entries.Unavailable"))
        peers.offered.set(.single(ClientSimilarOffer(isPremium: true, limit: 100)))
        XCTAssertTrue(run.wait { !run.shows("premium") })
        XCTAssertTrue(run.shows("Rain Notes"))
        peers.channels.set(.single([]))
        XCTAssertTrue(run.wait { !tabs(page).contains("similar") && page.value("tab") == "members" })
    }

    func testARowOpensTheChatAndNotAProfile() throws {
        let run = try sample()
        for (id, tab, title, expected) in [(mira, "common", "Kite Circle 2", ClientSampleChannels.circles[2].id), (diary, "similar", "Tide Tables", ClientSampleChannels.similar[1].id)] {
            let page = try open(id, tab, run)
            var chosen: [PeerId] = []
            run.pages?.chat = { chosen.append($0) }
            try run.tap(title)
            XCTAssertTrue(run.wait { chosen == [expected] })
            XCTAssertTrue(run.page === page)
        }
    }
}
