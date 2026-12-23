import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LoomAppDataImages {
    public let items: [String: ImageMediaReference], webFiles: [String: TelegramMediaWebFile], files: [String: FileMediaReference]
    public let secretItems: [String: ImageMediaReference], secretFiles: [String: FileMediaReference], photos: [String: ImageMediaReference]
    public init(_ items: [String: ImageMediaReference], webFiles: [String: TelegramMediaWebFile] = [:], files: [String: FileMediaReference] = [:], secretItems: [String: ImageMediaReference] = [:], secretFiles: [String: FileMediaReference] = [:], photos: [String: ImageMediaReference] = [:]) {
        (self.items, self.webFiles, self.files, self.secretItems, self.secretFiles, self.photos) = (items, webFiles, files, secretItems, secretFiles, photos)
    }
    var isEmpty: Bool { items.isEmpty && webFiles.isEmpty && files.isEmpty && secretItems.isEmpty && secretFiles.isEmpty && photos.isEmpty }
}

public struct LoomAppDataChartData {
    public let x: [Double], series: [Value]
    public init(x: [Double], series: [Value]) { (self.x, self.series) = (x, series) }
}

final class LoomAppDataChartStore {
    enum Kind: String {
        case lines, twoAxis, pie, area, bars, step, twoAxisStep, hourlyStep, twoAxisHourlyStep, twoAxis5MinStep, currency
        var zoomable: Bool { self == .step || self == .twoAxisStep }
    }
    typealias Load = (StatsGraph, Int64) -> Signal<StatsGraph?, NoError>

    private struct Entry { let graph: StatsGraph?, kind: Kind, currency: String, rate: Double, record: Value, source: String, load: Load? }
    private let parse: (String) throws -> LoomAppDataChartData
    private var entries: [String: Entry] = [:]
    private static var version = 0
    private var requested: [String: String] = [:]
    func resetRequests() { requested.removeAll() }
    func loadGraph(_ id: String, _ graph: StatsGraph, _ kind: Kind, _ load: () -> Void, detail: Load? = nil) -> Value {
        if case let .OnDemand(token) = graph {
            if requested.updateValue(token, forKey: id) != token { load() }
        } else { requested[id] = nil }
        return record(id, graph, kind: kind, seriesCount: id == "growthGraph" ? 1 : 2, detail: detail)
    }
    func records(_ graphs: [LoomAppDataStatistics.Graph], detail: Load? = nil) -> Value {
        var records: [String: Value] = [:]
        for source in graphs { records[source.id] = loadGraph(source.id, source.graph, source.kind, source.load, detail: detail) }
        return .record(LoomRecord(records))
    }
    init(parse: @escaping (String) throws -> LoomAppDataChartData) { self.parse = parse }
    func skeleton(_ id: String, seriesCount: Int) -> Value { store(id, ["state": "skeleton", "seriesCount": .int(seriesCount)], graph: nil, kind: .lines) }
    func clear(_ id: String) { entries[id] = nil }
    func record(_ id: String, _ graph: StatsGraph, kind: Kind, seriesCount: Int, currency: String = "", rate: Double = 1, detail: Load? = nil) -> Value {
        let load = kind.zoomable ? detail : nil
        if let current = entries[id], current.graph == graph, current.kind == kind, current.currency == currency, current.rate == rate, (current.load == nil) == (load == nil) { return current.record }
        switch graph {
        case let .Loaded(_, data):
            do { return store(id, fields(try parse(data), kind: kind, currency: currency, rate: rate, zoomable: load != nil, zoomed: false), graph: graph, kind: kind, currency: currency, rate: rate, load: load) } catch {
                return store(id, ["state": "error", "error": .string(error.localizedDescription)], graph: graph, kind: kind)
            }
        case .OnDemand: return store(id, ["state": "skeleton", "seriesCount": .int(seriesCount)], graph: graph, kind: kind, currency: currency, rate: rate, load: load)
        case let .Failed(error): return store(id, ["state": "error", "error": .string(error)], graph: graph, kind: kind)
        case .Empty:
            entries[id] = nil
            return ["id": .string(id), "state": "empty"]
        }
    }
    private func fields(_ data: LoomAppDataChartData, kind: Kind, currency: String = "", rate: Double = 1, zoomable: Bool, zoomed: Bool) -> [String: Value] {
        ["state": "chart", "kind": .string(kind.rawValue), "series": .list(data.series), "x": .list(data.x.map(Value.double)),
         "currency": .string(currency), "rate": .double(rate), "zoomable": .bool(zoomable), "zoomed": .bool(zoomed)]
    }
    func unavailable(_ id: String) -> Value { store(id, ["state": "unavailable"], graph: nil, kind: .lines) }
    func detail(source: String, x: Int64) -> Signal<Value?, NoError>? {
        guard let (id, entry) = entries.first(where: { $0.value.source == source }), let graph = entry.graph, let load = entry.load else { return nil }
        let parse = parse, kind = entry.kind, currency = entry.currency, rate = entry.rate
        return load(graph, x) |> take(1) |> map { [weak self] detail -> Value? in
            guard let self, case let .some(.Loaded(_, data)) = detail, let parsed = try? parse(data) else { return nil }
            var fields = self.fields(parsed, kind: kind, currency: currency, rate: rate, zoomable: false, zoomed: true)
            fields["id"] = .string(id)
            fields["source"] = .string(source)
            return .record(LoomRecord(fields))
        }
    }
    private func store(_ id: String, _ fields: [String: Value], graph: StatsGraph?, kind: Kind, currency: String = "", rate: Double = 1, load: Load? = nil) -> Value {
        Self.version += 1
        let source = "chart:\(id)#\(Self.version)"
        var fields = fields
        fields["source"] = .string(source)
        fields["id"] = .string(id)
        let record = Value.record(LoomRecord(fields))
        entries[id] = Entry(graph: graph, kind: kind, currency: currency, rate: rate, record: record, source: source, load: load)
        return record
    }
}

struct LoomAppDataStatistics {
    typealias Updates = Signal<LoomAppDataUpdate, NoError>
    typealias Graph = (id: String, graph: StatsGraph, kind: LoomAppDataChartStore.Kind, load: () -> Void)
    typealias Ranking = [(peerId: PeerId, counts: [String: Int32])]
    struct Group { let minDate: Int32, maxDate: Int32, overview: Value, graphs: [Graph], posters: Ranking, admins: Ranking, inviters: Ranking }
    struct Channel { let overview: Value, graphs: [Graph], interactions: [ChannelStatsPostInteractions] }
    struct ChannelSource { let states: Signal<Channel?, NoError>, stories: Signal<[EngineStoryItem], NoError>, detail: LoomAppDataChartStore.Load }
    struct PostSource {
        let stats: Signal<(any LoomAppDataPostStats)?, NoError>, counts: Signal<(views: Int, shares: Int)?, NoError>, load: LoomAppDataChartStore.Load
        let subject: StoryStatsPublicForwardsContext.Subject
    }

    let engine: TelegramEngine, charts: LoomAppDataChartStore, text: (Message) -> String, avatarName: (PeerId) -> String

    static func change(_ current: Double, from previous: Double) -> Value { .record(["current": .double(current), "previous": .double(previous)]) }

    func group(_ id: PeerId) -> Updates {
        let account = engine.account
        return deferred {
            let context = GroupStatsContext(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: id)
            return self.group(context.state |> map { $0.stats.map { Group($0, context) } }) |> afterDisposed { withExtendedLifetime(context) {} }
        }
    }
    func group(_ states: Signal<Group?, NoError>) -> Updates {
        let engine = engine, charts = charts
        return states |> deliverOnMainQueue |> mapToSignal { stats -> Updates in
            guard let stats else {
                charts.resetRequests()
                return .single(LoomAppDataUpdate(["dates": .null, "overview": .record([:]), "posters": .list([]), "admins": .list([]), "inviters": .list([]),
                                                  "charts": .record(["growthGraph": charts.skeleton("growthGraph", seriesCount: 1), "membersGraph": charts.skeleton("membersGraph", seriesCount: 2)])]))
            }
            let records = charts.records(stats.graphs), ids = Array(Set((stats.posters + stats.admins + stats.inviters).map(\.peerId)))
            return engine.data.get(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })) |> map { peers in
                let named = Set(ids.filter { id in peers[id].flatMap { $0 }.map { !$0.debugDisplayTitle.isEmpty } ?? false })
                func rows(_ ranking: Ranking) -> Value {
                    .list(ranking.map { peerId, counts in
                        var fields = counts.mapValues { Value.int(Int($0)) }
                        fields["id"] = .string(String(peerId.toInt64()))
                        fields["hasTitle"] = .bool(named.contains(peerId))
                        return .record(LoomRecord(fields))
                    })
                }
                return LoomAppDataUpdate(.record(["dates": .record(["minDate": .int(Int(stats.minDate)), "maxDate": .int(Int(stats.maxDate))]), "overview": stats.overview, "charts": records,
                                                  "posters": rows(stats.posters), "admins": rows(stats.admins), "inviters": rows(stats.inviters)]))
            }
        }
    }
    func channel(_ id: PeerId) -> Updates {
        let account = engine.account
        return deferred {
            let context = ChannelStatsContext(postbox: account.postbox, network: account.network, peerId: id)
            let storyList = PeerStoryListContext(account: account, peerId: id, isArchived: false, folderId: nil)
            storyList.loadMore()
            let source = ChannelSource(states: context.state |> map { $0.stats.map { Channel($0, context) } }, stories: storyList.state |> map { $0.items.map(\.storyItem) },
                                       detail: { [weak context] graph, x in context?.loadDetailedGraph(graph, x: x) ?? .complete() })
            return self.channel(id, source) |> afterDisposed { withExtendedLifetime((context, storyList)) {} }
        }
    }
    func channel(_ id: PeerId, _ source: ChannelSource) -> Updates {
        let charts = charts, text = text
        let messages = engine.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: id, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 100, fixedCombinedReadStates: nil)
            |> map { view, _, _ in view.entries.map(\.message) }
        let statistics = source.states |> deliverOnMainQueue |> map { stats -> (Channel?, Value) in
            guard let stats else {
                charts.resetRequests()
                return (nil, .record(["growthGraph": charts.skeleton("growthGraph", seriesCount: 1), "followersGraph": charts.skeleton("followersGraph", seriesCount: 2),
                                      "muteGraph": charts.skeleton("muteGraph", seriesCount: 2)]))
            }
            return (stats, charts.records(stats.graphs, detail: source.detail))
        }
        let peer = engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id))
        let posts = combineLatest(source.states, .single([]) |> then(messages), .single([]) |> then(source.stories), peer)
            |> map { stats, messages, stories, peer -> [LoomAppDataStatsPost] in
                guard let stats else { return [] }
                return LoomAppDataStatsPost.recent(stats.interactions, messages: messages, stories: stories, peer: peer)
            }
        let signal = combineLatest(queue: .mainQueue(), statistics, posts) |> map { statistics, posts -> LoomAppDataUpdate in
            let (stats, records) = statistics, shown = stats == nil ? [] : posts
            var images: [String: ImageMediaReference] = [:]
            let rows = shown.map { post -> Value in
                if let reference = post.imageReference { images[post.id] = reference }
                return post.record(text: text, image: post.imageReference == nil ? "" : "media:" + post.id)
            }
            return LoomAppDataUpdate(.record(["ready": true, "loading": .bool(stats == nil), "overview": stats?.overview ?? .record([:]), "charts": records, "posts": .list(rows)]),
                                     native: LoomAppDataImages(images))
        }
        return signal |> afterDisposed { withExtendedLifetime(charts) {} }
    }
}

private extension StatsValue { var record: Value { LoomAppDataStatistics.change(current, from: previous) } }

extension LoomAppDataStatistics.Group {
    init(_ stats: GroupStats, _ context: GroupStatsContext) {
        self.init(minDate: stats.period.minDate, maxDate: stats.period.maxDate,
                  overview: .record(["members": stats.members.record, "messages": stats.messages.record, "viewers": stats.viewers.record, "posters": stats.posters.record]),
                  graphs: [("growthGraph", stats.growthGraph, .lines, context.loadGrowthGraph), ("membersGraph", stats.membersGraph, .lines, context.loadMembersGraph),
                           ("newMembersBySourceGraph", stats.newMembersBySourceGraph, .bars, context.loadNewMembersBySourceGraph),
                           ("languagesGraph", stats.languagesGraph, .pie, context.loadLanguagesGraph), ("messagesGraph", stats.messagesGraph, .bars, context.loadMessagesGraph),
                           ("actionsGraph", stats.actionsGraph, .lines, context.loadActionsGraph), ("topHoursGraph", stats.topHoursGraph, .hourlyStep, context.loadTopHoursGraph),
                           ("topWeekdaysGraph", stats.topWeekdaysGraph, .area, context.loadTopWeekdaysGraph)],
                  posters: stats.topPosters.map { ($0.peerId, ["messageCount": $0.messageCount, "averageChars": $0.averageChars]) },
                  admins: stats.topAdmins.map { ($0.peerId, ["deletedCount": $0.deletedCount, "kickedCount": $0.kickedCount, "bannedCount": $0.bannedCount]) },
                  inviters: stats.topInviters.map { ($0.peerId, ["inviteCount": $0.inviteCount]) })
    }
}

extension LoomAppDataStatistics.Channel {
    init(_ stats: ChannelStats, _ context: ChannelStatsContext) {
        let always: [LoomAppDataStatistics.Graph] = [
            ("growthGraph", stats.growthGraph, .lines, context.loadGrowthGraph), ("followersGraph", stats.followersGraph, .lines, context.loadFollowersGraph),
            ("muteGraph", stats.muteGraph, .lines, context.loadMuteGraph), ("topHoursGraph", stats.topHoursGraph, .hourlyStep, context.loadTopHoursGraph)]
        let optional: [LoomAppDataStatistics.Graph] = [
            ("viewsBySourceGraph", stats.viewsBySourceGraph, .bars, context.loadViewsBySourceGraph),
            ("newFollowersBySourceGraph", stats.newFollowersBySourceGraph, .bars, context.loadNewFollowersBySourceGraph),
            ("languagesGraph", stats.languagesGraph, .pie, context.loadLanguagesGraph),
            ("interactionsGraph", stats.interactionsGraph, .twoAxisStep, context.loadInteractionsGraph),
            ("reactionsByEmotionGraph", stats.reactionsByEmotionGraph, .bars, context.loadReactionsByEmotionGraph),
            ("storyInteractionsGraph", stats.storyInteractionsGraph, .twoAxisStep, context.loadStoryInteractionsGraph),
            ("storyReactionsByEmotionGraph", stats.storyReactionsByEmotionGraph, .bars, context.loadStoryReactionsByEmotionGraph)]
        self.init(overview: .record(["followers": stats.followers.record,
                                     "enabledNotifications": .record(["value": .double(stats.enabledNotifications.value), "total": .double(stats.enabledNotifications.total)]),
                                     "viewsPerPost": stats.viewsPerPost.record, "viewsPerStory": stats.viewsPerStory.record, "sharesPerPost": stats.sharesPerPost.record,
                                     "sharesPerStory": stats.sharesPerStory.record, "reactionsPerPost": stats.reactionsPerPost.record, "reactionsPerStory": stats.reactionsPerStory.record]),
                  graphs: always + optional.filter { !$0.graph.isEmpty }, interactions: stats.postInteractions)
    }
}

enum LoomAppDataStatsPost {
    case message(Message, ChannelStatsPostInteractions), story(EngineStoryItem, EnginePeer, ChannelStatsPostInteractions)
    static func recent(_ counts: [ChannelStatsPostInteractions], messages: [Message], stories: [EngineStoryItem], peer: EnginePeer?) -> [LoomAppDataStatsPost] {
        let interactions = Dictionary(counts.map { ($0.postId, $0) }, uniquingKeysWith: { _, latest in latest })
        let messagePosts: [LoomAppDataStatsPost] = messages.compactMap { message in interactions[.message(id: message.id)].map { .message(message, $0) } }
        guard let peer else { return messagePosts }
        let storyPosts: [LoomAppDataStatsPost] = stories.compactMap { story in interactions[.story(peerId: peer.id, id: story.id)].map { .story(story, peer, $0) } }
        return messagePosts + storyPosts
    }
    static func key(_ id: MessageId) -> String { "message:\(id.peerId.toInt64()):\(id.namespace):\(id.id)" }
    static func messageId(_ key: String) -> MessageId? {
        let parts = key.split(separator: ":")
        guard parts.count == 4, parts[0] == "message", let peer = Int64(parts[1]), let namespace = Int32(parts[2]), let id = Int32(parts[3]) else { return nil }
        return MessageId(peerId: PeerId(peer), namespace: namespace, id: id)
    }
    var id: String {
        switch self {
        case let .message(message, _): return Self.key(message.id)
        case let .story(story, peer, _): return "story:\(peer.id.toInt64()):\(story.id)"
        }
    }
    func record(text: (Message) -> String, image: String) -> Value {
        let views: Int, date: Int32, title: Value, live: Bool, interactions: ChannelStatsPostInteractions
        switch self {
        case let .message(message, counts):
            let viewCount = message.attributes.lazy.compactMap { ($0 as? ViewCountMessageAttribute)?.count }.first ?? 0
            (views, date, title, live, interactions) = (Int(max(Int32(viewCount), counts.views)), message.timestamp, .string(text(message)), false, counts)
        case let .story(story, _, counts): (views, date, title) = (max(story.views?.seenCount ?? 0, Int(counts.views)), story.timestamp, .null)
            if case .liveStream = story.media { live = true } else { live = false }
            interactions = counts
        }
        return ["id": .string(id), "title": title, "date": .int(Int(date)), "views": .int(views),
                "shares": .int(Int(interactions.forwards)), "likes": .int(Int(interactions.reactions)), "image": .string(image),
                "story": .bool(isStory), "live": .bool(live)]
    }
    var isStory: Bool {
        if case .story = self { return true }
        return false
    }
    var imageReference: ImageMediaReference? {
        func preview(_ file: TelegramMediaFile) -> TelegramMediaImage? {
            guard file.isVideo && !file.isInstantVideo, let representation = file.previewRepresentations.first else { return nil }
            return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        switch self {
        case let .message(message, _):
            for media in message.media {
                if let image = media as? TelegramMediaImage { return .message(message: MessageReference(message), media: image) }
                if let file = media as? TelegramMediaFile, let image = preview(file) { return .message(message: MessageReference(message), media: image) }
                if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
                    if let image = content.image { return .message(message: MessageReference(message), media: image) }
                    if let file = content.file, let image = preview(file) { return .message(message: MessageReference(message), media: image) }
                }
            }
            return nil
        case let .story(story, peer, _):
            let media = story.media._asMedia(), image = (media as? TelegramMediaImage) ?? (media as? TelegramMediaFile).flatMap(preview)
            guard let image, let reference = PeerReference(peer._asPeer()) else { return nil }
            return .story(peer: reference, id: story.id, media: image)
        }
    }
}

extension LoomAppDataStatistics {
    static func post(_ id: String, _ engine: TelegramEngine) -> PostSource? {
        if let messageId = LoomAppDataStatsPost.messageId(id) {
            let context = MessageStatsContext(account: engine.account, messageId: messageId)
            return PostSource(stats: context.state |> map { $0.stats }, counts: .single(nil), load: { context.loadDetailedGraph($0, x: $1) }, subject: .message(messageId: messageId))
        }
        let parts = id.split(separator: ":")
        guard parts.count == 3, parts[0] == "story", let peer = Int64(parts[1]).map(PeerId.init), let story = Int32(parts[2]) else { return nil }
        let context = StoryStatsContext(account: engine.account, peerId: peer, storyId: story)
        let counts = engine.messages.getStory(peerId: peer, id: story) |> take(1) |> map { item in item?.views.map { (views: $0.seenCount, shares: $0.forwardCount) } }
        return PostSource(stats: context.state |> map { $0.stats }, counts: counts, load: { context.loadDetailedGraph($0, x: $1) }, subject: .story(peerId: peer, id: story))
    }
    func post(_ source: PostSource, forwards state: Signal<StoryStatsPublicForwardsContext.State, NoError>) -> Updates {
        let postbox = engine.account.postbox, charts = charts, avatarName = avatarName, load = source.load
        let forwards = Signal<StoryStatsPublicForwardsContext.State, NoError>.single(.Loading) |> then(state) |> deliverOnMainQueue
        let ready = forwards |> map { $0.hasLoadedOnce } |> distinctUntilChanged
        let loading: Value = .record(["ready": false, "forwards": .list([]), "charts": .list(["interactions", "reactions"].map { id in
            .record(["id": .string(id), "chart": charts.skeleton(id, seriesCount: 2)])
        })])
        let content = combineLatest(source.stats, ready, source.counts) |> mapToSignal { stats, ready, counts -> Signal<(Value, Int, [Value])?, NoError> in
            guard let stats, ready else { return .single(nil) }
            let counts = stats.counts ?? counts, delta = stats.interactionsGraphDelta
            let graphs = combineLatest(Self.postGraph(stats.interactionsGraph, x: delta * 1000, load: load), Self.postGraph(stats.reactionsGraph, x: delta, load: load)) |> deliverOnMainQueue
            return graphs |> map { interactions, reactions -> (Value, Int, [Value])? in
                var rows: [Value] = []
                for (graphId, graph, kind, delta) in [("interactions", interactions, LoomAppDataChartStore.Kind.twoAxisStep, Optional(delta)), ("reactions", reactions, .bars, nil)] {
                    guard let graph else { continue }
                    var fields: [String: Value] = ["id": .string(graphId), "chart": graph.map { charts.record(graphId, $0, kind: kind, seriesCount: 2) } ?? charts.unavailable(graphId)]
                    if let delta { fields["delta"] = .int(Int(delta)) }
                    rows.append(.record(LoomRecord(fields)))
                }
                return (.int(counts?.views ?? 0), counts?.shares ?? 0, rows)
            }
        }
        var stored = Set<PeerId>()
        let signal = combineLatest(queue: .mainQueue(), content, forwards) |> map { content, forwards -> LoomAppDataUpdate in
            guard let (views, totalShares, chartRows) = content else { return LoomAppDataUpdate(loading) }
            var ids = Set<String>(), peers: [Peer] = [], rows: [Value] = []
            for forward in forwards.forwards {
                let row = Self.forwardRecord(forward, avatarName: avatarName)
                guard ids.insert(row.id).inserted else { continue }
                if let peer = row.peer { peers.append(peer) }
                rows.append(row.value)
            }
            let unseen = forwards.forwards.flatMap(Self.forwardPeers).filter { stored.insert($0.id).inserted }
            if !unseen.isEmpty {
                _ = postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: unseen, update: { _, updated in updated })
                }.startStandalone()
            }
            return LoomAppDataUpdate(.record(["ready": true, "views": views, "publicShares": .int(Int(forwards.count)), "privateShares": .int(Self.privateShares(total: totalShares, publicShares: Int(forwards.count))),
                "loadingMore": .bool(forwards.isLoadingMore), "canLoadMore": .bool(forwards.canLoadMore),
                "charts": .list(chartRows), "forwards": .list(rows),
            ]), native: peers)
        }
        return signal |> afterDisposed { withExtendedLifetime((load, charts)) {} }
    }
    static func privateShares(total: Int, publicShares: Int) -> Int { max(0, total - publicShares) }

    private static func postGraph(_ graph: StatsGraph, x: Int64, load: @escaping LoomAppDataChartStore.Load) -> Signal<StatsGraph??, NoError> {
        if case .Empty = graph { return .single(nil) }
        guard case .OnDemand = graph else { return .single(.some(graph)) }
        let request = load(graph, x) |> timeout(30.0, queue: .mainQueue(), alternate: .single(nil)) |> map { result -> StatsGraph?? in
            switch result {
            case let .some(.Loaded(token, data)): return .some(.Loaded(token: token, data: data))
            case let .some(.Failed(error)): return .some(.Failed(error: error))
            default: return .some(nil)
            }
        }
        return .single(.some(graph)) |> then(request)
    }
    private static func forwardPeers(_ forward: StoryStatsPublicForwardsContext.State.Forward) -> [Peer] {
        switch forward {
        case let .message(message): return message.peers.map { $0.1 }
        case let .story(peer, _): return [peer._asPeer()]
        }
    }
    static func forwardRecord(_ forward: StoryStatsPublicForwardsContext.State.Forward, avatarName: (PeerId) -> String) -> (id: String, peer: Peer?, value: Value) {
        let id: String, peer: Peer?, timestamp: Int32, views, shares: Int, reactions: Int, kind: String
        var live = false
        switch forward {
        case let .message(message):
            let post = message._asMessage()
            (id, peer) = (LoomAppDataStatsPost.key(message.id), post.effectiveAuthor)
            (timestamp, views, shares) = (message.timestamp, post.attributes.lazy.compactMap { ($0 as? ViewCountMessageAttribute)?.count }.first ?? 0, post.attributes.lazy.compactMap { ($0 as? ForwardCountMessageAttribute)?.count }.first ?? 0)
            reactions = post.attributes.lazy.compactMap { $0 as? ReactionsMessageAttribute }.first?.reactions.reduce(0) { $0 + Int($1.count) } ?? 0
            kind = "message"
        case let .story(author, story):
            (id, peer, timestamp, views) = ("story:\(author.id.toInt64()):\(story.id)", author._asPeer(), story.timestamp, story.views?.seenCount ?? 0)
            (shares, reactions, kind) = (story.views?.forwardCount ?? 0, story.views?.reactedCount ?? 0, "story")
            if case .liveStream = story.media { live = true }
        }
        return (id, peer, .record(["id": .string(id), "peer": .string(peer.map { String($0.id.toInt64()) } ?? ""),
                                   "title": .string(peer.map(Self.forwardTitle) ?? ""), "date": .int(Int(timestamp)),
                                   "avatar": .string(peer.map { avatarName($0.id) } ?? ""), "kind": .string(kind), "live": .bool(live),
                                   "views": .int(views), "shares": .int(shares), "reactions": .int(reactions)]))
    }
    private static func forwardTitle(_ peer: Peer) -> String {
        switch EnginePeer(peer) {
        case let .user(user): return [user.firstName, user.lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        case let .channel(channel): return channel.title
        case let .legacyGroup(group): return group.title
        case let .community(community): return community.title
        case .secretChat: return ""
        }
    }
}

protocol LoomAppDataPostStats {
    var interactionsGraph: StatsGraph { get }
    var interactionsGraphDelta: Int64 { get }
    var reactionsGraph: StatsGraph { get }
    var counts: (views: Int, shares: Int)? { get }
}

extension MessageStats: LoomAppDataPostStats { var counts: (views: Int, shares: Int)? { (views, forwards) } }
extension StoryStats: LoomAppDataPostStats { var counts: (views: Int, shares: Int)? { nil } }
