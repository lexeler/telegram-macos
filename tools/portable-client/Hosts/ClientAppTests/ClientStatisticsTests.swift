@testable import ClientApp
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientStatisticsTests: SampleProfileTests {
    private let club = ClientSampleChannels.club.id
    private let diary = ClientSampleChannels.diary.id
    private let json = ##"{"columns":[["x",1700000000000,1700086400000],["y0",12,15],["y1",3,0]],"types":{"x":"x","y0":"line","y1":"bar"},"names":{"y0":"Joined","y1":"Left"},"colors":{"y0":"GREEN#4BD964","y1":"#fe3c30"}}"##

    private func charts() -> LoomAppDataChartStore {
        LoomAppDataChartStore {
            let data = try StatisticsChartColumns.data($0)
            return LoomAppDataChartData(x: data.x, series: data.series)
        }
    }

    private func field(_ screen: Screen?, _ path: String...) -> Value { path.dropFirst().reduce(screen?.value(path[0]) ?? .null) { $0.fields?[$1] ?? .null } }

    private func opened(_ run: SampleProfile, _ id: PeerId) throws -> Screen {
        let profile = try run.open(id)
        XCTAssertTrue(run.wait { self.field(profile, "person", "stats") == true })
        try run.tap("stats")
        XCTAssertTrue(run.wait { run.page !== profile && self.field(run.page, "data", "charts") != .null })
        return try XCTUnwrap(run.page)
    }

    private func post(_ id: Int32) -> String { LoomAppDataStatsPost.key(MessageId(peerId: diary, namespace: Namespaces.Message.Cloud, id: id)) }

    func testAGraphKeepsItsDatesNamesAndColors() throws {
        let data = try StatisticsChartColumns.data(json)
        XCTAssertEqual(data.x, [1_700_000_000, 1_700_086_400])
        XCTAssertEqual(data.series, [
            ["id": "y0", "name": "Joined", "color": "#34C759", "values": [.double(12), .double(15)]],
            ["id": "y1", "name": "Left", "color": "#FE3C30", "values": [.double(3), .double(0)]],
        ])
        for broken in ["", "[]", "{}", #"{"error":"none"}"#] { XCTAssertThrowsError(try StatisticsChartColumns.data(broken), broken) }
    }

    func testAGraphOnDemandIsRequestedOnce() {
        let charts = charts()
        var loads = 0
        func state(_ graph: StatsGraph) -> Value? { charts.records([("growthGraph", graph, .lines, { loads += 1 })]).fields?["growthGraph"]?.fields?["state"] }
        XCTAssertEqual(state(.OnDemand(token: "a")), "skeleton")
        XCTAssertEqual(state(.OnDemand(token: "a")), "skeleton")
        XCTAssertEqual(loads, 1)
        XCTAssertEqual(state(.Loaded(token: nil, data: json)), "chart")
        XCTAssertEqual(loads, 1)
        XCTAssertEqual(state(.OnDemand(token: "b")), "skeleton")
        XCTAssertEqual(loads, 2)
        charts.resetRequests()
        _ = state(.OnDemand(token: "b"))
        XCTAssertEqual(loads, 3)
    }

    func testFailedBrokenAndEmptyGraphs() {
        let charts = charts()
        func record(_ graph: StatsGraph) -> [String: Value] { charts.records([("muteGraph", graph, .lines, {})]).fields?["muteGraph"]?.fields?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:] }
        XCTAssertEqual(record(.Failed(error: "Not enough data"))["error"], "Not enough data")
        XCTAssertEqual(record(.Failed(error: "Not enough data"))["state"], "error")
        XCTAssertEqual(record(.Loaded(token: nil, data: "{}"))["state"], "error")
        XCTAssertEqual(record(.Empty), ["id": "muteGraph", "state": "empty"])
    }

    func testStatisticsNeedTheRightAndAServer() {
        let data = CachedChannelData()
        XCTAssertFalse(ClientStatistics.isOffered(nil))
        XCTAssertFalse(ClientStatistics.isOffered(CachedGroupData()))
        XCTAssertFalse(ClientStatistics.isOffered(data.withUpdatedStatsDatacenterId(2)))
        XCTAssertFalse(ClientStatistics.isOffered(data.withUpdatedFlags([.canViewStats])))
        XCTAssertTrue(ClientStatistics.isOffered(data.withUpdatedFlags([.canViewStats]).withUpdatedStatsDatacenterId(2)))
    }

    func testOnlyAnAdminsChannelHasTheRow() throws {
        let run = try sample(), postbox = run.account.postbox
        func rows(_ peer: Peer, _ data: CachedChannelData, editing: Bool) throws -> [Value] {
            let stored = postbox.transaction { transaction in
                transaction.updatePeersInternal([peer]) { $1 }
                transaction.updatePeerCachedData(peerIds: [peer.id]) { _, _ in data }
            }
            let view = try XCTUnwrap(first(stored |> mapToSignal { postbox.peerView(id: peer.id) }) { $0.cachedData != nil })
            return ClientStructure(view, run.labels)?.rows(editing: editing).compactMap { $0.fields?["key"] == "stats" ? $0.fields?["title"] : nil } ?? []
        }
        let offered = CachedChannelData().withUpdatedFlags([.canViewStats]).withUpdatedStatsDatacenterId(2), boostsOnly = CachedChannelData().withUpdatedFlags([.canViewStats])
        for editing in [false, true] {
            XCTAssertEqual(try rows(SamplePeers.channel(50, [.canPostMessages], broadcast: true), offered, editing: editing), ["Statistics"])
            XCTAssertEqual(try rows(SamplePeers.channel(51, nil, owner: true, broadcast: true), offered, editing: editing), ["Statistics"])
            XCTAssertEqual(try rows(SamplePeers.channel(52, [.canPostMessages], broadcast: true), boostsOnly, editing: editing), [])
            XCTAssertEqual(try rows(SamplePeers.channel(53, nil, broadcast: true), offered, editing: editing), [])
            XCTAssertEqual(try rows(SamplePeers.channel(54, [.canPostMessages]), offered, editing: editing), [])
        }
    }

    func testProfileWithoutTheRightHasNoButton() throws {
        let run = try sample(), profile = try run.open(SamplePeers.id(7, Namespaces.Peer.CloudGroup))
        XCTAssertTrue(run.wait { self.field(profile, "person", "kind") == "group" })
        XCTAssertEqual(field(profile, "person", "stats"), false)
    }

    func testTheRowsOfTheProfileAndOfEditOpenTheStatistics() throws {
        let run = try sample(), profile = try run.open(diary)
        XCTAssertTrue(run.wait { self.field(profile, "person", "administration").asList?.contains { $0.fields?["key"] == "stats" } == true })
        XCTAssertEqual(profile.emitted?("manage", ["stats"]), true)
        XCTAssertTrue(run.wait { self.field(run.page, "data", "charts") != .null })
        run.pages?.back()
        try run.act("Navigation.Edit")
        XCTAssertTrue(run.wait { run.page !== profile && run.page?.value("data") != .null })
        let editor = try XCTUnwrap(run.page)
        editor.send("open", ["stats"])
        XCTAssertTrue(run.wait { run.page !== editor && self.field(run.page, "data", "charts") != .null })
        XCTAssertEqual(run.shown("page")?["title"], "Channel Statistics")
    }

    func testChannelStatistics() throws {
        let run = try sample(), page = try opened(run, diary)
        XCTAssertEqual(field(page, "data", "loading"), true)
        XCTAssertEqual(field(page, "data", "charts", "growthGraph", "state"), "skeleton")
        XCTAssertTrue(run.wait { self.field(page, "data", "charts", "interactionsGraph", "state") == "chart" })
        XCTAssertEqual(run.shown("page")?["title"], "Channel Statistics")
        XCTAssertEqual(field(page, "data", "overview", "followers"), LoomAppDataStatistics.change(151, from: 138))
        XCTAssertEqual(field(page, "data", "charts").fields?.count, 9)
        XCTAssertTrue(field(page, "data", "charts").fields?.allSatisfy { $0.value.fields?["state"] == "chart" } == true)
        let posts = field(page, "data", "posts").asList ?? []
        XCTAssertEqual(posts.count, Int(ClientSampleChannels.diaryPosts))
        let newest = posts.first { $0.fields?["id"] == .string(post(ClientSampleChannels.diaryPosts)) }?.fields
        XCTAssertEqual(newest?["title"], "Mostly stratus today")
        XCTAssertEqual(newest?["views"], 64)
        XCTAssertEqual(newest?["image"], "")
        XCTAssertTrue(posts.contains { $0.fields?["image"]?.asString?.hasPrefix("media:message:") == true })
        let date = run.labels.fullDate(Int32(newest?["date"]?.asInt ?? 0))
        XCTAssertNotNil(date.range(of: #"^\w{3} \d+, 20\d\d at \d\d:\d\d$"#, options: .regularExpression), date)
        page.scroller.map { $0.scrollOffset.y = $0.maxScrollOffset }
        XCTAssertTrue(run.wait {
            var isShown = false
            page.root.forEachDescendant { if $0.style.text == date { isShown = true } }
            return isShown
        })
    }

    func testAPageClosedWhileItLoadsIsReleased() throws {
        let run = try sample()
        weak var closed: Screen?
        try { closed = try opened(run, diary) }()
        XCTAssertEqual(field(closed, "data", "loading"), true)
        run.pages?.back()
        XCTAssertTrue(run.wait { closed == nil })
        XCTAssertFalse(run.wait(1.5) { run.page?.title == "Channel Statistics" })
    }

    func testADayOpensAndClosesInTheInteractions() throws {
        let run = try sample(), page = try opened(run, diary)
        XCTAssertTrue(run.wait { self.field(page, "data", "charts", "interactionsGraph", "state") == "chart" })
        let chart = try XCTUnwrap(field(page, "data", "charts", "interactionsGraph").fields), day = try XCTUnwrap(chart["x"]?.asList?.last)
        XCTAssertEqual(chart["zoomable"], true)
        page.send("statsChartZoom", [chart["source"] ?? .null, day])
        XCTAssertTrue(run.wait { self.field(page, "chartDetails", "interactionsGraph", "data", "zoomed") == true })
        let hours = field(page, "chartDetails", "interactionsGraph", "data", "x").asList ?? []
        XCTAssertEqual(hours.count, 24)
        XCTAssertEqual(hours.first, day)
        page.send("statsChartZoomOut", ["interactionsGraph"])
        XCTAssertEqual(field(page, "chartDetails", "interactionsGraph"), .null)
        let growth = field(page, "data", "charts", "growthGraph")
        XCTAssertEqual(growth.fields?["zoomable"], false)
        page.send("statsChartZoom", [growth.fields?["source"] ?? .null, day])
        XCTAssertFalse(run.wait(1) { self.field(page, "chartDetails", "growthGraph") != .null })
    }

    func testPostStatisticsAndItsPublicShares() throws {
        let run = try sample(), channel = try opened(run, diary)
        XCTAssertTrue(run.wait { self.field(channel, "data", "posts").asList?.isEmpty == false })
        var revealed: MessageId?
        run.pages?.reveal = { revealed = $0 }
        channel.send("open", [.string(post(27))])
        XCTAssertTrue(run.wait { run.page !== channel && self.field(run.page, "data", "ready") == true })
        let page = try XCTUnwrap(run.page)
        XCTAssertEqual(run.shown("page")?["title"], "Message Statistics")
        XCTAssertEqual(field(page, "data", "views"), .int(ClientSampleChannels.views(27)))
        XCTAssertEqual(field(page, "data", "publicShares"), 14)
        XCTAssertEqual(field(page, "data", "privateShares"), 27)
        XCTAssertTrue(run.wait { self.field(page, "data", "charts").asList?.compactMap { $0.fields?["chart"]?.fields?["state"] } == ["chart", "chart"] })
        XCTAssertEqual(field(page, "data", "charts").asList?.first?.fields?["delta"], 3600)
        XCTAssertEqual(field(page, "data", "forwards").asList?.count, 10)
        XCTAssertEqual(field(page, "data", "canLoadMore"), true)
        page.send("loadMore", ["list"])
        page.send("loadMore", ["list"])
        XCTAssertTrue(run.wait { self.field(page, "data", "forwards").asList?.count == 14 })
        XCTAssertEqual(field(page, "data", "canLoadMore"), false)
        let first = try XCTUnwrap(field(page, "data", "forwards").asList?.first?.fields)
        XCTAssertEqual(first["title"], "Kite Club")
        page.send("open", [first["id"] ?? .null])
        XCTAssertEqual(revealed, MessageId(peerId: club, namespace: Namespaces.Message.Cloud, id: ClientSampleChannels.clubPosts))
    }

    func testGroupStatisticsAndItsTopMembers() throws {
        let run = try sample(), page = try opened(run, club)
        XCTAssertTrue(run.wait { self.field(page, "data", "charts", "topHoursGraph", "state") == "chart" })
        XCTAssertEqual(run.shown("page")?["title"], "Group Statistics")
        XCTAssertEqual(field(page, "data", "charts", "topWeekdaysGraph", "error"), "Not enough data to display.")
        XCTAssertEqual(["posters", "admins", "inviters"].map { field(page, "data", $0).asList?.count }, [13, 2, 4])
        XCTAssertTrue(run.wait { page.value("members").asList?.count == 13 })
        XCTAssertEqual(field(page, "data", "posters").asList?.first?.fields?["hasTitle"], true)
        page.scroller.map { $0.scrollOffset.y = $0.maxScrollOffset }
        try run.tap("posters-" + String(ClientSampleChannels.flyers[0].id.toInt64()))
        XCTAssertTrue(run.wait { run.page !== page && self.field(run.page, "person", "title") == "Kite Flyer 1" })
    }

    func testTheSameShareIsListedOnce() throws {
        let run = try sample(), statistics = LoomAppDataStatistics(engine: TelegramEngine(account: run.account), charts: charts(), text: { $0.text }, avatarName: { "peer:\($0.toInt64())" })
        struct Post: LoomAppDataPostStats {
            let interactionsGraph = StatsGraph.Empty, interactionsGraphDelta: Int64 = 86_400, reactionsGraph = StatsGraph.Empty
            let counts: (views: Int, shares: Int)?
        }
        let message = SamplePeers.service(.unknown, in: ClientSampleChannels.club, by: ClientSampleChannels.club)
        var state = StoryStatsPublicForwardsContext.State.Empty
        (state.forwards, state.count) = ([.message(EngineMessage(message)), .message(EngineMessage(message))], 3)
        func value(_ own: (views: Int, shares: Int)?, _ other: (views: Int, shares: Int)?) -> [String: Value] {
            let source = LoomAppDataStatistics.PostSource(stats: .single(Post(counts: own)), counts: .single(other), load: { _, _ in .single(nil) }, subject: .message(messageId: message.id))
            return first(statistics.post(source, forwards: .single(state)), where: { $0.value.fields?["publicShares"] == 3 })?.value.fields?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:]
        }
        let post = value((900, 5), nil), story = value(nil, (70, 1))
        XCTAssertEqual(post["forwards"]?.asList?.count, 1)
        XCTAssertEqual(post["charts"], [])
        XCTAssertEqual([post["views"], post["publicShares"], post["privateShares"]], [900, 3, 2])
        XCTAssertEqual([story["views"], story["publicShares"], story["privateShares"]], [70, 3, 0])
    }

    func testOnlyAPostIsNamedByItsKey() {
        let id = MessageId(peerId: diary, namespace: Namespaces.Message.Cloud, id: 27)
        XCTAssertEqual(LoomAppDataStatsPost.messageId(LoomAppDataStatsPost.key(id)), id)
        for key in ["", "message:1:0", "message:1:0:x", "message:1:0:5:6", "story:\(diary.toInt64()):4"] { XCTAssertNil(LoomAppDataStatsPost.messageId(key), key) }
    }
}

final class ClientPostStatisticsMenuTests: XCTestCase {
    private func menu(_ sample: SampleApp, _ peer: PeerId, _ id: Int32) throws -> [String] {
        let message = try XCTUnwrap(sample.history?.message(MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id))), history = try XCTUnwrap(sample.app.screens["history"])
        XCTAssertEqual(history.emitted?("drawnRow", [.int(Int(message.stableId)), "menu"]), true)
        sample.draw()
        return sample.app.window?.value("menu").asList?.compactMap { ClientMenus.name($0.fields?["id"]) } ?? []
    }

    private func open(_ sample: SampleApp, _ peer: PeerId, _ id: Int32) throws {
        sample.app.main?.open(peer)
        try sample.settle("posts") { (sample.app.screens["history"]?.count("rows") ?? 0) > 1 && sample.history?.peerId == peer && sample.history?.message(MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id)) != nil && sample.history?.showsStatistics == true }
    }

    func testAPostWithAHundredViewsHasStatistics() throws {
        let sample = try SampleApp(self, opensSettings: false), diary = ClientSampleChannels.diary.id, club = ClientSampleChannels.club.id
        try open(sample, club, ClientSampleChannels.clubPosts)
        let message = try menu(sample, club, ClientSampleChannels.clubPosts)
        XCTAssertTrue(message.contains("copyLink") && !message.contains("viewStatistics"), "\(message)")
        _ = sample.app.window?.emitted?("menuClosed", [])
        try open(sample, diary, ClientSampleChannels.diaryPosts)
        let fresh = try menu(sample, diary, ClientSampleChannels.diaryPosts)
        XCTAssertTrue(fresh.contains("copyLink") && !fresh.contains("viewStatistics"), "\(fresh)")
        _ = sample.app.window?.emitted?("menuClosed", [])
        let items = try menu(sample, diary, ClientSampleChannels.diaryPosts - 1)
        let index = try XCTUnwrap(items.firstIndex(of: "viewStatistics"), "\(items)")
        XCTAssertEqual(sample.app.window?.emitted?("menuPick", [.int(index)]), true)
        try sample.settle("statistics of the post") { sample.page?.value("data").fields?["ready"] == true }
        XCTAssertEqual(sample.title, "Message Statistics")
    }
    func testPostsNearTheScreenAreCountedOnce() throws {
        let diary = ClientSampleChannels.diary.id, newest = MessageId(peerId: diary, namespace: Namespaces.Message.Cloud, id: ClientSampleChannels.diaryPosts)
        var counted: [MessageId] = []
        func opened(_ sample: SampleApp, _ peer: PeerId) throws {
            sample.app.main?.open(peer)
            try sample.settle("chat") { sample.history?.peerId == peer }
            sample.history?.viewed = { counted += $0 }
        }
        let unused = try SampleApp(self, opensSettings: false, presence: ClientPresence(isUsed: false))
        try opened(unused, diary)
        XCTAssertThrowsError(try unused.settle("no views", within: 2) { !counted.isEmpty })
        let sample = try SampleApp(self, opensSettings: false)
        try opened(sample, ClientSampleChannels.club.id)
        XCTAssertThrowsError(try sample.settle("no views", within: 2) { !counted.isEmpty })
        try opened(sample, diary)
        try sample.settle("views") { counted.contains(newest) }
        XCTAssertFalse(counted.contains { $0.id == 1 })
        let list = try XCTUnwrap(sample.app.screens["history"]?.scroller)
        (list.scrollOffset.y, list.sticksToBottom) = (0, false)
        try sample.settle("older posts") { counted.contains { $0.id == 1 } }
        sample.history?.newest()
        XCTAssertThrowsError(try sample.settle("no views again", within: 2) { Set(counted).count != counted.count })
    }
}
