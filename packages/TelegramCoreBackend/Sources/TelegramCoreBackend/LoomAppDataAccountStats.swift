import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

struct LoomAppDataNatives { let items: [Any] }

extension LoomAppDataAccountBackend {
    private func statistics(_ charts: LoomAppDataChartStore) -> LoomAppDataStatistics {
        LoomAppDataStatistics(engine: engine, charts: charts, text: hooks.messageText, avatarName: hooks.avatarName)
    }
    func groupStats(_ id: PeerId) -> AppDataSignal { statistics(LoomAppDataChartStore(parse: hooks.chartData)).group(id) }
    func channelStats(_ id: PeerId) -> AppDataSignal {
        let charts = LoomAppDataChartStore(parse: hooks.chartData)
        chartStores.add(charts)
        return statistics(charts).channel(id)
    }
    func postStats(_ id: String) -> AppDataSignal? {
        guard let source = LoomAppDataStatistics.post(id, engine) else { return nil }
        let statistics = statistics(LoomAppDataChartStore(parse: hooks.chartData))
        return scoped(\.postForwards[id], { StoryStatsPublicForwardsContext(account: $0.engine.account, subject: source.subject) }) { _, forwards in statistics.post(source, forwards: forwards.state) }
    }
    func channelBoosts(_ id: PeerId, _ records: LoomAppDataRecords) -> AppDataSignal {
        let account = engine.account, engine = engine, prefix = { [weak context = hooks.context] in context?.meUrlPrefix ?? "https://t.me/" }
        return scoped(\.boosterLists[id], { _ in ChannelBoostersContext(account: account, peerId: id, gift: false) }) { _, boosters in
            let peer = engine.data.subscribe(EngineItem.Peer.Peer(id: id))
            return combineLatest(peer, engine.peers.getChannelBoostStatus(peerId: id), boosters.state) |> deliverOnMainQueue |> map { peer, status, state -> LoomAppDataUpdate in
                let address = peer.flatMap { $0.addressName } ?? "c/\(id.id._internalGetInt64Value())"
                return LoomAppDataUpdate(.record(["status": status.map(Self.boostStatusRecord) ?? .null,
                    "prepaid": .list((status?.prepaidGiveaways ?? []).map(Self.prepaidGiveawayRecord)),
                    "boosters": .list(state.boosts.map { Self.boosterRecord($0, records) }), "boosterCount": .integer(state.count),
                    "loadingMore": .bool(state.isLoadingMore), "canLoadMore": .bool(state.canLoadMore), "link": .string(peer == nil ? "" : prefix() + address + "?boost"),
                ]), native: state.boosts.compactMap { $0.peer?._asPeer() })
            }
        }
    }
    static func boostStatusRecord(_ status: ChannelBoostStatus) -> Value {
        ["level": .int(status.level), "boosts": .int(status.boosts), "current": .int(status.currentLevelBoosts),
         "next": status.nextLevelBoosts.map(Value.int) ?? .null, "premiumValue": .double(status.premiumAudience?.value ?? 0),
         "premiumTotal": .double(status.premiumAudience?.total ?? 0)]
    }
    static func prepaidGiveawayRecord(_ prepaid: PrepaidGiveaway) -> Value {
        var fields: [String: Value] = ["id": .string(String(prepaid.id)), "quantity": .integer(prepaid.quantity)]
        switch prepaid.prize {
        case let .premium(months): fields["months"] = .int(Int(months))
        case let .stars(stars, boosts):
            fields["stars"] = .int(Int(stars))
            fields["boosts"] = .int(Int(boosts))
        }
        return .record(LoomRecord(fields))
    }
    static func boosterRecord(_ booster: ChannelBoostersContext.State.Boost, _ records: LoomAppDataRecords) -> Value {
        var fields: [String: Value] = ["id": .string(booster.id), "slug": .optionalString(booster.slug), "expires": .integer(booster.expires),
                                       "multiplier": .integer(booster.multiplier), "giveaway": .bool(booster.flags.contains(.isGiveaway)),
                                       "gift": .bool(booster.flags.contains(.isGift))]
        if let peer = booster.peer { fields["peer"] = records.peer(peer, presence: nil) } else if let stars = booster.stars { fields["stars"] = .int(Int(stars)) } else {
            fields["date"] = .integer(booster.date)
            fields["expiresAt"] = .integer(booster.expires)
            fields["unclaimed"] = .bool(booster.flags.contains(.isUnclaimed))
        }
        return .record(LoomRecord(fields))
    }
    func chartDetail(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard case .chartDetail(let inputSource, let inputX) = requestWrite.fields else { return }
        let source = inputSource
        guard let milliseconds = Int64(exactly: (inputX * 1_000).rounded()),
              let detail = chartStores.allObjects.lazy.compactMap({ $0.detail(source: source, x: milliseconds) }).first else {
            return call.fail("unavailable")
        }
        call.waiveTimeout()
        call.onCancel((hooks.pending(detail |> deliverOnMainQueue, call) |> take(1)).start(next: { value in if let value { call.reply(value) } else { call.fail("failed") } }).dispose)
    }
}
