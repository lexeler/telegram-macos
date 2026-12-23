import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

protocol ClientStatisticsSource: AnyObject {
    func group(_ id: PeerId, in statistics: LoomAppDataStatistics) -> LoomAppDataStatistics.Updates
    func channel(_ id: PeerId, in statistics: LoomAppDataStatistics) -> LoomAppDataStatistics.Updates
    func post(_ id: String, in statistics: LoomAppDataStatistics) -> LoomAppDataStatistics.Updates?
    func moreForwards()
}

final class ClientEngineStatistics: ClientStatisticsSource {
    private var forwards: StoryStatsPublicForwardsContext?

    func group(_ id: PeerId, in statistics: LoomAppDataStatistics) -> LoomAppDataStatistics.Updates { statistics.group(id) }

    func channel(_ id: PeerId, in statistics: LoomAppDataStatistics) -> LoomAppDataStatistics.Updates { statistics.channel(id) }

    func post(_ id: String, in statistics: LoomAppDataStatistics) -> LoomAppDataStatistics.Updates? {
        guard let source = LoomAppDataStatistics.post(id, statistics.engine) else { return nil }
        let forwards = StoryStatsPublicForwardsContext(account: statistics.engine.account, subject: source.subject)
        self.forwards = forwards
        return statistics.post(source, forwards: forwards.state)
    }

    func moreForwards() { forwards?.loadMore() }
}

final class ClientStatistics: LoomAppDataBackend {
    let hub = LoomAppDataHub()
    private let account: ClientAccount
    private let avatars: ClientAvatars
    private let statistics: LoomAppDataStatistics
    private let source: any ClientStatisticsSource
    private var stills: [String: ClientSharedStill] = [:]

    init(_ account: ClientAccount, labels: ClientLabels, avatars: ClientAvatars, source: any ClientStatisticsSource) {
        (self.account, self.avatars, self.source) = (account, avatars, source)
        let charts = LoomAppDataChartStore { json in
            let data = try StatisticsChartColumns.data(json)
            return LoomAppDataChartData(x: data.x, series: data.series)
        }
        statistics = LoomAppDataStatistics(engine: account.engine, charts: charts, text: { labels.preview($0) }, avatarName: { "peer:\($0.toInt64())" })
    }

    static func isOffered(_ data: CachedPeerData?) -> Bool {
        guard let channel = data as? CachedChannelData else { return false }
        return channel.flags.contains(.canViewStats) && channel.statsDatacenterId > 0
    }

    private func read(_ fields: LoomReadRequest.Fields) -> LoomAppDataStatistics.Updates? {
        switch fields {
        case let .groupStats(id): return Int64(id).map { source.group(PeerId($0), in: statistics) }
        case let .channelStats(id): return Int64(id).map { source.channel(PeerId($0), in: statistics) }
        case let .postStats(id): return source.post(id, in: statistics)
        default: return nil
        }
    }

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard let updates = read(request.fields) else { return account.start(request, emit) }
        let disposable = (updates |> deliverOnMainQueue).start(next: emit)
        return { disposable.dispose() }
    }

    func setting(_ key: String) -> LoomAppSetting? { account.setting(key) }

    func present(_ native: Any, for call: LoomCall) {
        guard let images = native as? LoomAppDataImages else { return account.present(native, for: call) }
        stills = images.items.reduce(into: [:]) { $0["media:" + $1.key] = ClientSharedStill($1.value) }
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        if case .loadPostForwards = request.fields { source.moreForwards() } else { account.perform(request, call) }
    }

    func write(_ request: LoomWriteRequest, _ call: LoomCall) {
        guard case let .chartDetail(chart, x) = request.fields else { return account.write(request, call) }
        guard let x = Int64(exactly: (x * 1000).rounded()), let detail = statistics.charts.detail(source: chart, x: x) else { return call.fail("unavailable") }
        call.waiveTimeout()
        call.onCancel((detail |> deliverOnMainQueue).start(next: { value in
            if let value { call.reply(value) } else { call.fail("failed") }
        }).dispose)
    }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard let still = stills[name] else { return false }
        ClientSharedStill.draw(still, avatars.pictures, canvas, rect, Radii(name.hasPrefix("media:story:") ? Double(rect.width) / 2 : 4))
        return true
    }
}

extension ClientPages {
    func openStatistics(_ id: PeerId, isGroup: Bool = false) { openStatistics(isGroup ? "statistics.groups" : "channel.statistics", ["peerId": .string(String(id.toInt64()))]) }

    func openPostStatistics(_ id: String) {
        let parts = id.split(separator: ":").map(String.init)
        guard parts.count >= 3 else { return }
        openStatistics("statistics.message", ["peerId": .string(parts[1]), "postId": .string(id), "isStory": .bool(parts[0] == "story")])
    }

    private func openStatistics(_ id: String, _ state: [String: Value]) {
        let statistics = ClientStatistics(account, labels: labels, avatars: avatars, source: account.sample ? ClientSampleStatistics() : ClientEngineStatistics())
        let made = make(id, state, backend: statistics) { [weak self] libraries in
            libraries.implementAction("navigate.postStats") { arguments, _ in self?.openPostStatistics(arguments.first?.asString ?? "") }
            libraries.implementAction("navigate.forward") { arguments, _ in
                guard let id = arguments.first?.asString.flatMap(LoomAppDataStatsPost.messageId) else { return self?.unavailable() ?? () }
                self?.reveal(id)
            }
        }
        guard let made else { return }
        made.draw { [weak made, avatars] name, canvas, rect in statistics.draw(name, canvas, rect) || avatars.draw(name, canvas, rect, on: made) }
        push(id, made)
    }
}
