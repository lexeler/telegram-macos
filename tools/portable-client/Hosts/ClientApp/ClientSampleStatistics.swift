import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSampleStatistics: ClientStatisticsSource {
    private typealias Line = (name: String, color: String, values: [Int])
    private typealias Drawing = (id: String, kind: LoomAppDataChartStore.Kind, graph: StatsGraph)

    private struct Post: LoomAppDataPostStats {
        let interactionsGraph: StatsGraph
        let interactionsGraphDelta: Int64
        let reactionsGraph: StatsGraph
        let counts: (views: Int, shares: Int)?
    }

    private static let day = 86_400
    private static let sources = [("Sky Watchers", 5210), ("Morning Field", 3480), ("Cloud Atlas", 2975), ("Weather Notes", 1840), ("Paper and String", 1322), ("North Shore", 960), ("Slow Walks", 744),
                                  ("Lake Path", 512), ("Good Wind", 431), ("Kite Makers", 388), ("Balcony Sky", 240), ("Window Seat", 172), ("Grey Days", 96)]

    private let today = Int(Date().timeIntervalSince1970) / ClientSampleStatistics.day * ClientSampleStatistics.day
    private let forwards = ValuePromise(StoryStatsPublicForwardsContext.State.Loading, ignoreRepeated: false)
    private var shown = StoryStatsPublicForwardsContext.State.Empty
    private var waiting: [StoryStatsPublicForwardsContext.State.Forward] = []

    private static func after(_ seconds: Double, _ work: @escaping () -> Void) { let _ = (Signal<Void, NoError>.single(()) |> delay(seconds, queue: .mainQueue())).start(next: work) }

    private static func wave(_ count: Int, _ base: Double, swing: Double, trend: Double = 0, seed: Double) -> [Int] {
        (0 ..< count).map { index in
            let place = Double(index)
            return max(0, Int(base + trend * place + swing * (sin(place * 0.9 + seed) + sin(place * 0.37 + seed * 2)) / 2))
        }
    }

    private static func overview(_ changes: [(String, Double, Double)], _ others: [String: Value] = [:]) -> Value {
        .record(LoomRecord(changes.reduce(into: others) { $0[$1.0] = LoomAppDataStatistics.change($1.1, from: $1.2) }))
    }

    private static func graph(_ x: [Int], _ type: String, _ lines: [Line]) -> StatsGraph {
        let keyed = lines.enumerated().map { ("y\($0)", $1) }
        let object: [String: Any] = [
            "columns": [["x"] + x as [Any]] + keyed.map { [$0] + $1.values as [Any] }, "types": Dictionary(uniqueKeysWithValues: keyed.map { ($0.0, type) } + [("x", "x")]),
            "names": Dictionary(uniqueKeysWithValues: keyed.map { ($0, $1.name) }), "colors": Dictionary(uniqueKeysWithValues: keyed.map { ($0, $1.color) }),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return .Empty }
        return .Loaded(token: "sample", data: String(decoding: data, as: UTF8.self))
    }

    private func days(_ type: String, _ lines: [Line]) -> StatsGraph {
        let count = lines.first?.values.count ?? 0
        return Self.graph((0 ..< count).map { (today - (count - 1 - $0) * Self.day) * 1000 }, type, lines)
    }

    private static func hours(from start: Int?, _ type: String, _ lines: [Line]) -> StatsGraph {
        graph((0 ..< (lines.first?.values.count ?? 0)).map { hour in start.map { ($0 + hour * 3600) * 1000 } ?? hour }, type, lines)
    }

    private func states(_ drawings: [Drawing], later: Set<String>) -> Signal<[LoomAppDataStatistics.Graph]?, NoError> {
        let loaded = ValuePromise(Set<String>(), ignoreRepeated: true)
        var known = Set<String>()
        let load = { (id: String) in Self.after(0.5) { known.insert(id); loaded.set(known) } }
        let graphs = loaded.get() |> map { loaded -> [LoomAppDataStatistics.Graph]? in
            drawings.map { drawing in (drawing.id, later.contains(drawing.id) && !loaded.contains(drawing.id) ? .OnDemand(token: drawing.id) : drawing.graph, drawing.kind, { load(drawing.id) }) }
        }
        return .single(nil) |> then(graphs |> delay(0.4, queue: .mainQueue()))
    }

    func group(_ id: PeerId, in statistics: LoomAppDataStatistics) -> LoomAppDataStatistics.Updates {
        let people = ClientSampleChannels.flyers.map(\.id), now = Int32(today)
        let drawings: [Drawing] = [
            ("growthGraph", .lines, days("line", [("Total members", "BLUE#3497ED", Self.wave(90, 96, swing: 4, trend: 0.6, seed: 1))])),
            ("membersGraph", .lines, days("line", [("Joined", "GREEN#4BD964", Self.wave(90, 7, swing: 6, seed: 2)), ("Left", "RED#FE3C30", Self.wave(90, 3, swing: 3, seed: 4))])),
            ("newMembersBySourceGraph", .bars, days("bar", [("Groups", "GREEN#4BD964", Self.wave(60, 3, swing: 3, seed: 1)), ("Invite links", "BLUE#3497ED", Self.wave(60, 4, swing: 3, seed: 3)), ("Search", "GOLDEN#F5BD25", Self.wave(60, 2, swing: 2, seed: 5))])),
            ("languagesGraph", .pie, days("area", [("English", "BLUE#3497ED", Self.wave(30, 60, swing: 8, seed: 1)), ("Norwegian", "RED#FE3C30", Self.wave(30, 34, swing: 6, seed: 2)), ("Swedish", "LIGHTGREEN#8CC152", Self.wave(30, 18, swing: 5, seed: 3))])),
            ("messagesGraph", .bars, days("bar", [("Messages", "BLUE#3497ED", Self.wave(90, 140, swing: 90, trend: 0.4, seed: 2))])),
            ("actionsGraph", .lines, days("line", [("Viewing members", "BLUE#3497ED", Self.wave(90, 82, swing: 20, seed: 3)), ("Posting members", "GREEN#4BD964", Self.wave(90, 31, swing: 14, seed: 6))])),
            ("topHoursGraph", .hourlyStep, Self.hours(from: nil, "step", [("This week", "BLUE#3497ED", Self.wave(24, 40, swing: 34, seed: 4)), ("Last week", "GREEN#4BD964", Self.wave(24, 36, swing: 30, seed: 4.4))])),
            ("topWeekdaysGraph", .area, .Failed(error: "Not enough data to display.")),
        ]
        let overview = Self.overview([("members", 151, 138), ("messages", 1264, 1102), ("viewers", 118, 121), ("posters", 47, 39)])
        let posters = (0 ..< 13).map { (place: Int) -> (peerId: PeerId, counts: [String: Int32]) in (people[place], ["messageCount": Int32(240 - 17 * place), "averageChars": Int32(48 + 7 * place % 30)]) }
        let admins: LoomAppDataStatistics.Ranking = [(people[0], ["deletedCount": 12, "kickedCount": 1, "bannedCount": 2]), (people[1], ["deletedCount": 5, "kickedCount": 0, "bannedCount": 0])]
        let inviters = (2 ..< 6).map { (place: Int) -> (peerId: PeerId, counts: [String: Int32]) in (people[place], ["inviteCount": Int32(11 - place)]) }
        let week = now - Int32(6 * Self.day)
        let states = states(drawings, later: ["languagesGraph", "messagesGraph", "topHoursGraph"]) |> map { graphs -> LoomAppDataStatistics.Group? in
            guard let graphs else { return nil }
            return LoomAppDataStatistics.Group(minDate: week, maxDate: now, overview: overview, graphs: graphs, posters: posters, admins: admins, inviters: inviters)
        }
        return statistics.group(states)
    }

    func channel(_ id: PeerId, in statistics: LoomAppDataStatistics) -> LoomAppDataStatistics.Updates {
        let views: Line = ("Views", "BLUE#3497ED", Self.wave(90, 620, swing: 260, trend: 3, seed: 2)), shares: Line = ("Shares", "GREEN#4BD964", Self.wave(90, 18, swing: 14, seed: 5))
        let drawings: [Drawing] = [
            ("growthGraph", .lines, days("line", [("Total followers", "BLUE#3497ED", Self.wave(90, 84, swing: 3, trend: 0.75, seed: 1))])),
            ("followersGraph", .lines, days("line", [("Joined", "GREEN#4BD964", Self.wave(90, 9, swing: 7, seed: 2)), ("Left", "RED#FE3C30", Self.wave(90, 4, swing: 4, seed: 4))])),
            ("muteGraph", .lines, days("line", [("Muted", "RED#FE3C30", Self.wave(90, 6, swing: 5, seed: 3)), ("Unmuted", "GREEN#4BD964", Self.wave(90, 4, swing: 4, seed: 1))])),
            ("topHoursGraph", .hourlyStep, Self.hours(from: nil, "step", [("This week", "BLUE#3497ED", Self.wave(24, 50, swing: 40, seed: 4)), ("Last week", "GREEN#4BD964", Self.wave(24, 44, swing: 36, seed: 4.5))])),
            ("viewsBySourceGraph", .bars, days("bar", [("Followers", "BLUE#3497ED", Self.wave(60, 420, swing: 140, seed: 1)), ("URL", "GREEN#4BD964", Self.wave(60, 90, swing: 50, seed: 3)), ("Search", "GOLDEN#F5BD25", Self.wave(60, 40, swing: 30, seed: 5))])),
            ("newFollowersBySourceGraph", .bars, days("bar", [("URL", "GREEN#4BD964", Self.wave(60, 5, swing: 4, seed: 2)), ("Channels", "INDIGO#7F79F3", Self.wave(60, 3, swing: 3, seed: 6))])),
            ("languagesGraph", .pie, days("area", [("English", "BLUE#3497ED", Self.wave(30, 70, swing: 9, seed: 2)), ("Norwegian", "RED#FE3C30", Self.wave(30, 41, swing: 6, seed: 3)), ("German", "GOLDEN#F5BD25", Self.wave(30, 17, swing: 5, seed: 4))])),
            ("interactionsGraph", .twoAxisStep, days("step", [views, shares])),
            ("reactionsByEmotionGraph", .bars, days("bar", [("👍", "BLUE#3497ED", Self.wave(60, 24, swing: 16, seed: 1)), ("❤", "RED#FE3C30", Self.wave(60, 15, swing: 11, seed: 3)), ("🔥", "ORANGE#FF8A00", Self.wave(60, 7, swing: 6, seed: 5))])),
        ]
        let overview: [(String, Double, Double)] = [("followers", 151, 138), ("viewsPerPost", 412, 455), ("sharesPerPost", 9, 7), ("reactionsPerPost", 21, 21), ("viewsPerStory", 0, 0), ("sharesPerStory", 0, 0), ("reactionsPerStory", 0, 0)]
        let records = Self.overview(overview, ["enabledNotifications": ["value": 87, "total": 151]])
        let interactions = (1 ... ClientSampleChannels.diaryPosts).map { post in
            ChannelStatsPostInteractions(postId: .message(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: post)), views: Int32(ClientSampleChannels.views(post)), forwards: post % 5, reactions: post % 9)
        }
        let states = states(drawings, later: ["viewsBySourceGraph", "newFollowersBySourceGraph", "languagesGraph", "interactionsGraph", "reactionsByEmotionGraph"]) |> map { graphs -> LoomAppDataStatistics.Channel? in
            guard let graphs else { return nil }
            return LoomAppDataStatistics.Channel(overview: records, graphs: graphs, interactions: interactions)
        }
        let detail: LoomAppDataChartStore.Load = { _, x in
            let hour: [Line] = [("Views", "BLUE#3497ED", Self.wave(24, 26, swing: 20, seed: 1)), ("Shares", "GREEN#4BD964", Self.wave(24, 2, swing: 2, seed: 3))]
            return .single(Self.hours(from: Int(x / 1000), "step", hour)) |> delay(0.4, queue: .mainQueue())
        }
        return statistics.channel(id, LoomAppDataStatistics.ChannelSource(states: states, stories: .single([]), detail: detail))
    }

    func post(_ id: String, in statistics: LoomAppDataStatistics) -> LoomAppDataStatistics.Updates? {
        guard let message = LoomAppDataStatsPost.messageId(id) else { return nil }
        let start = today - 2 * Self.day
        let reactions = days("bar", [("👍", "BLUE#3497ED", Self.wave(14, 6, swing: 5, seed: 1)), ("❤", "RED#FE3C30", Self.wave(14, 4, swing: 3, seed: 3))])
        let post = Post(interactionsGraph: Self.hours(from: start, "step", [("Views", "BLUE#3497ED", Self.wave(48, 14, swing: 12, seed: 2)), ("Shares", "GREEN#4BD964", Self.wave(48, 1, swing: 2, seed: 5))]), interactionsGraphDelta: 3600,
                        reactionsGraph: .OnDemand(token: "reactions"), counts: (ClientSampleChannels.views(message.id), 41))
        let source = LoomAppDataStatistics.PostSource(stats: .single(nil) |> then(.single(post) |> delay(0.4, queue: .mainQueue())), counts: .single(nil), load: { _, _ in .single(reactions) |> delay(0.4, queue: .mainQueue()) }, subject: .message(messageId: message))
        waiting = Self.reposts(before: start)
        shown.canLoadMore = true
        shown.count = Int32(waiting.count)
        moreForwards()
        return statistics.post(source, forwards: forwards.get())
    }

    func moreForwards() {
        guard shown.canLoadMore, !shown.isLoadingMore else { return }
        shown.isLoadingMore = true
        if !shown.forwards.isEmpty { forwards.set(shown) }
        Self.after(0.5) { [self] in
            shown.forwards += waiting.prefix(10)
            waiting.removeFirst(min(10, waiting.count))
            (shown.isLoadingMore, shown.canLoadMore) = (false, !waiting.isEmpty)
            forwards.set(shown)
        }
    }

    private static func reposts(before time: Int) -> [StoryStatsPublicForwardsContext.State.Forward] {
        let club = ClientSampleChannels.club, own = [(club as Peer, ClientSampleChannels.clubPosts, 151)]
        let others = sources.enumerated().map { index, source in (ClientSample.channel(Int64(700 + index), source.0, .broadcast(TelegramChannelBroadcastInfo(flags: [])), status: .left) as Peer, Int32(40 + index), source.1) }
        return (own + others).enumerated().map { index, item in
            let (peer, id, views) = item, attributes: [MessageAttribute] = [ViewCountMessageAttribute(count: views), ForwardCountMessageAttribute(count: views / 400),
                ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: Int32(views / 90), chosenOrder: nil)], recentPeers: [], topPeers: [])]
            return .message(EngineMessage(Message(stableId: UInt32(index), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                                                  timestamp: Int32(time + 7200 * (index + 1)), flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "", attributes: attributes, media: [],
                                                  peers: SimpleDictionary([peer.id: peer]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])))
        }
    }
}
