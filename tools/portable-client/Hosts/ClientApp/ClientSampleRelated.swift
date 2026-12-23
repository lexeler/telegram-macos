import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientSampleRelatedPeers: ClientRelatedPeers {
    private final class Groups: ClientCommonGroupsList {
        private static let page = 32
        private let all: [Peer]
        private let shown: Promise<ClientCommonGroups>
        private var count = page

        init(_ all: [Peer]) {
            self.all = all
            shown = Promise(Self.first(Self.page, of: all))
        }

        var state: Signal<ClientCommonGroups, NoError> { shown.get() }

        func more() {
            guard count < all.count else { return }
            count += Self.page
            shown.set(.single(Self.first(count, of: all)))
        }

        private static func first(_ count: Int, of all: [Peer]) -> ClientCommonGroups { ClientCommonGroups(peers: Array(all.prefix(count)), hasMore: count < all.count) }
    }

    let offer: Signal<ClientSimilarOffer, NoError> = .single(ClientSimilarOffer(limit: 100))

    func commonGroups(_ id: PeerId) -> any ClientCommonGroupsList { Groups(id == ClientSample.people[0].peer.id ? ClientSampleChannels.circles : []) }

    func similarChannels(_ id: PeerId) -> Signal<[ClientSimilarChannel], NoError> {
        .single(id == ClientSampleChannels.diary.id ? zip(ClientSampleChannels.similar, [48_200, 9_731, 1_204, 86]).map { ClientSimilarChannel(peer: $0, subscribers: $1) } : [])
    }
}
