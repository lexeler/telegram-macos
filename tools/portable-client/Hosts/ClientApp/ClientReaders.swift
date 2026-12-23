import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientReaders {
    struct Person {
        let peer: Peer
        var reaction: MessageReaction.Reaction?
        var time: Int32?
    }

    struct State {
        var reactions: [Person] = []
        var readers: [Person] = []
        var total = 0
        var more = false
    }

    private static let most = 200

    private(set) var rows: [Value] = []
    var changed: (() -> Void)?
    private let message: Message
    private let menus: ClientMenus
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let list: EngineMessageReactionListContext?
    private let watching = MetaDisposable()

    init(_ main: ClientMain, _ message: Message, avatars: ClientAvatars) {
        (self.message, menus, labels, self.avatars) = (message, main.menus, main.labels, avatars)
        let list = main.app.sample ? nil : main.engine.messages.messageReactionList(message: EngineMessage(message), readStats: nil, reaction: nil)
        self.list = list
        show(nil)
        let state = list.map { combineLatest($0.state, main.engine.messages.messageReadStats(id: message.id)) |> map { Self.state($0, $1) } } ?? ClientSample.readers(main.account.postbox, message)
        watching.set((state |> deliverOnMainQueue).start(next: { [weak self] in
            self?.show($0)
            self?.changed?()
            if $0.more, $0.reactions.count < Self.most { self?.list?.loadMore() }
        }))
    }

    deinit { watching.dispose() }

    static func state(_ list: EngineMessageReactionListContext.State, _ stats: MessageReadStats?) -> State {
        let times = stats?.readTimestamps ?? [:]
        return State(reactions: list.items.map { Person(peer: $0.peer._asPeer(), reaction: $0.reaction, time: $0.timestamp ?? times[$0.peer.id]) },
                     readers: stats?.peers.map { Person(peer: $0._asPeer(), time: times[$0.id]) } ?? [], total: list.totalCount, more: list.canLoadMore)
    }

    static func facts(_ message: Message, peer: Peer?, cached: CachedPeerData?, account: PeerId, configuration: AppConfiguration) -> [String: Value] {
        let reactions = message.effectiveReactionsAttribute(isTags: false), group = peer as? TelegramGroup, user = peer as? TelegramUser
        let size = group?.participantCount ?? (cached as? CachedChannelData)?.participantsSummary.memberCount.map { Int($0) }
        let isSupergroup: Bool = { if case .group? = (peer as? TelegramChannel)?.info { return true } else { return false } }()
        func limit(_ name: String) -> Value { (configuration.data?[name] as? Double).map { .double($0) } ?? .null }
        return [
            "scheduled": false, "bot": .bool(user?.botInfo != nil), "reactions": .int(reactions?.reactions.count ?? 0), "canView": .bool(reactions?.canViewList == true), "group": .bool(group != nil), "supergroup": .bool(isSupergroup),
            "size": size.map { .int($0) } ?? .null, "user": .bool(user != nil), "privateDates": (cached as? CachedUserData).map { .bool($0.flags.contains(.readDatesPrivate)) } ?? .null,
            "incoming": .bool(message.flags.contains(.Incoming)), "own": .bool(message.author?.id == account), "action": .bool(message.media.contains { $0 is TelegramMediaAction }),
            "unconsumed": .bool(message.attributes.contains { ($0 as? ConsumableContentMessageAttribute)?.consumed == false }), "sent": .int(Int(message.timestamp)), "now": .int(Int(Date().timeIntervalSince1970)),
            "maxSize": limit("chat_read_mark_size_threshold"), "expiry": limit("chat_read_mark_expire_period"),
        ]
    }

    private func show(_ state: State?) {
        let file = message.media.lazy.compactMap { $0 as? TelegramMediaFile }.first, reactions = message.effectiveReactionsAttribute(isTags: false)?.reactions ?? []
        let people = (state?.reactions ?? []) + (state?.readers ?? []), split = state?.reactions.count ?? 0
        for person in people { _ = avatars.name(person.peer) }
        let described = people.enumerated().map { index, person -> Value in
            ["index": .int(index), "peer": .int(Int(person.peer.id.toInt64())), "reacted": .bool(person.reaction != nil), "shortName": .string(labels.short(person.peer)), "time": person.time.map { .int(Int($0)) } ?? .null]
        }
        let now = Int(Date().timeIntervalSince1970)
        let facts: [String: Value] = [
            "pending": .bool(state == nil), "initial": .int(reactions.reduce(0) { $0 + Int($1.count) }), "hasReactions": .bool(!reactions.isEmpty), "hasPeer": .bool(message.peers[message.id.peerId] != nil),
            "direct": .bool(message.id.peerId.namespace == Namespaces.Peer.CloudUser), "video": .bool(file?.isInstantVideo == true), "voice": .bool(file?.isVoice == true), "sent": .int(Int(message.timestamp)), "now": .int(now),
            "reactions": .list(Array(described[..<split])), "readers": .list(Array(described[split...])), "more": .bool(state?.more == true), "total": .int(state?.total ?? 0), "packs": 0,
        ]
        rows = (menus.value("chat.read.menu", "menu", facts, slot: "items")?.asList ?? []).map { row in
            guard var fields = row.fields else { return row }
            fields["branch"] = "read"
            fields["items"] = .list((fields["items"]?.asList ?? []).compactMap { $0.fields?["index"]?.asInt }.filter(people.indices.contains).compactMap { self.row(people[$0], now: now) })
            return .record(LoomRecord(fields))
        }
    }

    private func row(_ person: Person, now: Int) -> Value? {
        let id = Int(person.peer.id.toInt64())
        let facts: [String: Value] = [
            "id": .int(id), "name": .string(labels.person(person.peer)), "shortName": .string(labels.short(person.peer)), "now": .int(now), "time": person.time.map { .int(Int($0)) } ?? .null,
            "reacted": .bool(person.reaction != nil), "artwork": .bool(person.reaction != nil),
        ]
        guard var fields = menus.value("chat.peer.menu", "menu", facts, slot: "items")?.asList?.first?.fields else { return nil }
        fields["id"] = ["peer": .int(id)]
        if let reaction = person.reaction { fields["accessory"] = ["source": .string(ClientReactions.drawing(reaction)), "width": 16, "height": 16, "gap": fields["accessory"]?.fields?["gap"] ?? 0] }
        return .record(LoomRecord(fields))
    }
}
