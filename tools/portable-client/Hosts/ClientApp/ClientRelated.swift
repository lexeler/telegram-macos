import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientCommonGroups {
    var peers: [Peer]
    var isLoading = false
    var hasMore = false
}

protocol ClientCommonGroupsList: AnyObject {
    var state: Signal<ClientCommonGroups, NoError> { get }
    func more()
}

struct ClientSimilarChannel {
    let peer: Peer
    let subscribers: Int32
}

struct ClientSimilarOffer {
    var isPremium = false
    var limit = 0
}

protocol ClientRelatedPeers {
    var offer: Signal<ClientSimilarOffer, NoError> { get }
    func commonGroups(_ id: PeerId) -> any ClientCommonGroupsList
    func similarChannels(_ id: PeerId) -> Signal<[ClientSimilarChannel], NoError>
}

struct ClientEngineRelatedPeers: ClientRelatedPeers {
    private final class Groups: ClientCommonGroupsList {
        private let context: GroupsInCommonContext

        init(_ context: GroupsInCommonContext) { self.context = context }

        var state: Signal<ClientCommonGroups, NoError> {
            context.state |> map { state in
                var page = ClientCommonGroups(peers: state.peers.compactMap(\.chatMainPeer), isLoading: state.dataState == .loading)
                if case .ready(canLoadMore: true) = state.dataState { page.hasMore = true }
                return page
            }
        }

        func more() { context.loadMore() }
    }

    let engine: TelegramEngine

    var offer: Signal<ClientSimilarOffer, NoError> {
        engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId), TelegramEngine.EngineData.Item.Configuration.App()) |> map { user, config in
            ClientSimilarOffer(isPremium: user?.isPremium == true, limit: ClientAccount.configValue(config.data?["recommended_channels_limit_premium"]).asInt ?? 0)
        }
    }

    func commonGroups(_ id: PeerId) -> any ClientCommonGroupsList { Groups(GroupsInCommonContext(account: engine.account, peerId: id)) }

    func similarChannels(_ id: PeerId) -> Signal<[ClientSimilarChannel], NoError> {
        let _ = engine.peers.requestRecommendedChannels(peerId: id, forceUpdate: true).start()
        return engine.peers.recommendedChannels(peerId: id) |> map { ($0?.channels ?? []).map { ClientSimilarChannel(peer: $0.peer._asPeer(), subscribers: $0.subscribers) } }
    }
}

final class ClientRelated {
    static let common = "common", similar = "similar"

    private let id: PeerId
    private let account: PeerId
    private let peers: any ClientRelatedPeers
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let changed: () -> Void
    private let watching = DisposableSet()
    private var list: (any ClientCommonGroupsList)?
    private var groups = ClientCommonGroups(peers: [], isLoading: true)
    private var channels: [ClientSimilarChannel] = []
    private var count: Int32 = 0
    private var offer = ClientSimilarOffer()

    init(_ id: PeerId, account: PeerId, peers: any ClientRelatedPeers, labels: ClientLabels, avatars: ClientAvatars, changed: @escaping () -> Void) {
        (self.id, self.account, self.peers, self.labels, self.avatars, self.changed) = (id, account, peers, labels, avatars, changed)
        guard id.namespace == Namespaces.Peer.CloudChannel else { return }
        watching.add(combineLatest(queue: .mainQueue(), peers.similarChannels(id), peers.offer).start(next: { [weak self] in
            guard let self else { return }
            (channels, offer) = ($0, $1)
            changed()
        }))
    }

    deinit { watching.dispose() }

    static func kinds(_ id: PeerId, account: PeerId, groups: Int32, channels: Int) -> [String] {
        (id.namespace == Namespaces.Peer.CloudUser && id != account && groups > 0 ? [common] : []) + (id.namespace == Namespaces.Peer.CloudChannel && channels > 0 ? [similar] : [])
    }

    var kinds: [String] { Self.kinds(id, account: account, groups: count, channels: channels.count) }

    func update(_ view: PeerView) { count = (view.cachedData as? CachedUserData)?.commonGroupCount ?? 0 }

    func open(_ kind: String) {
        guard kind == Self.common, list == nil else { return }
        let list = peers.commonGroups(id)
        self.list = list
        watching.add((list.state |> deliverOnMainQueue).start(next: { [weak self] in
            self?.groups = $0
            self?.changed()
        }))
    }

    func more(_ kind: String) {
        if kind == Self.common, groups.hasMore, !groups.isLoading { list?.more() }
    }

    func value(_ kind: String) -> Value? {
        switch kind {
        case Self.common:
            let rows = groups.peers.map { peer -> Value in ["id": .string(String(peer.id.toInt64())), "title": .string(labels.person(peer)), "avatar": .string(avatars.name(peer))] }
            return ["rows": .list(rows), "loading": .bool(groups.isLoading), "more": .bool(groups.hasMore)]
        case Self.similar: return ["rows": .list(channels.map(row)), "loading": false, "more": false, "premium": .bool(offer.isPremium), "limit": .int(offer.limit)]
        default: return nil
        }
    }

    private func row(_ channel: ClientSimilarChannel) -> Value {
        let peer = channel.peer, isWarned = peer.isScam || peer.isFake
        let trust = peer.isScam ? "VoiceOver.Common.Scam" : peer.isFake ? "VoiceOver.Common.Fake" : "VoiceOver.Common.Verified"
        return ["id": .string(String(peer.id.toInt64())), "title": .string(labels.person(peer)), "avatar": .string(avatars.name(peer)), "subscribers": .int(Int(channel.subscribers)),
                "markWidth": isWarned ? 36 : peer.isVerified ? 16 : .null, "trust": .string(isWarned || peer.isVerified ? labels.text(trust) : "")]
    }
}
