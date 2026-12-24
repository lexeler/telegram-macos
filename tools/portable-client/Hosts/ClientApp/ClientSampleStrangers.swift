import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

extension ClientSample {
    static let seller = person(20), refusing = person(21), courier = person(12), organizer = person(22), neighbour = person(23), raffle = person(15)
    static let deals = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(14))
    private static let warned: PeerStatusSettings.Flags = [.canReport, .canBlock]

    private static func person(_ id: Int64) -> PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)) }

    static func setStatus(_ transaction: Transaction, _ id: PeerId, _ change: @escaping (inout PeerStatusSettings) -> Void) {
        transaction.updatePeerCachedData(peerIds: [id]) { _, data in
            func changed(_ old: PeerStatusSettings?) -> PeerStatusSettings {
                var settings = old ?? PeerStatusSettings()
                change(&settings)
                return settings
            }
            if let group = data as? CachedGroupData { return group.withUpdatedPeerStatusSettings(changed(group.peerStatusSettings)) }
            if let channel = data as? CachedChannelData { return channel.withUpdatedPeerStatusSettings(changed(channel.peerStatusSettings)) }
            let user = data as? CachedUserData ?? CachedUserData()
            return user.withUpdatedPeerStatusSettings(changed(user.peerStatusSettings))
        }
    }

    static func fillStrangers(_ transaction: Transaction, now: Int32) {
        let bot = user(15, "Raffle Bot", username: "raffle_sample_bot", isBot: true).peer
        let group = TelegramGroup(id: deals, title: "Weekend Deals", photo: [], participantCount: 48, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: now - 900_000, version: 1)
        transaction.updatePeersInternal([bot, group]) { $1 }
        transaction.updatePeerCachedData(peerIds: [deals]) { _, _ in CachedGroupData() }
        for (chat, text, minutes) in [(bot.id, "You were added to a raffle. Open the menu to take part.", Int32(43_000)), (deals, "Everything must go, write to me for the list", 46_000)] {
            keep([StoreMessage(id: MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now - minutes * 60, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                               forwardInfo: nil, authorId: chat == deals ? seller : chat, text: text, attributes: [], media: [])], in: chat, last: 1, transaction)
        }
        for id in [seller, refusing] { setStatus(transaction, id) { $0.flags = warned.union([.canAddContact, .addExceptionWhenAddingContact]) } }
        setStatus(transaction, courier) { $0.flags = warned.union([.canAddContact, .autoArchived]) }
        setStatus(transaction, neighbour) { $0.flags = .canShareContact }
        setStatus(transaction, deals) { $0.flags = .canReport }
        setStatus(transaction, bot.id) { $0 = PeerStatusSettings(flags: warned, botInviterId: seller) }
        setStatus(transaction, organizer) { $0 = PeerStatusSettings(flags: warned, requestChatTitle: "Harbour Swimmers", requestChatDate: now - 90_000, requestChatIsChannel: false) }
    }

    static func safety(_ engine: TelegramEngine) -> ChatPeerSafety {
        let postbox = engine.account.postbox
        func answer<T>(_ value: T, _ change: @escaping (Transaction) -> Void) -> Signal<T, NoError> {
            postbox.transaction { transaction in
                change(transaction)
                return value
            } |> delay(0.3, queue: .mainQueue())
        }
        return ChatPeerSafety(
            block: { id in
                answer(()) { transaction in
                    setStatus(transaction, id) { $0.flags = [] }
                    transaction.updatePeerCachedData(peerIds: [id]) { ($1 as? CachedUserData)?.withUpdatedIsBlocked(true) ?? $1 }
                } |> ignoreValues
            },
            report: { id in answer(()) { setStatus($0, id) { $0.flags = [] } } },
            reportInvitation: { id in answer(true) { setStatus($0, id) { $0.flags.remove(.canReport) } } },
            removeChat: { engine.peers.removePeerChat(peerId: $0, reportChatSpam: $1) }
        )
    }

    static func addContact(_ id: PeerId, _ firstName: String, _ lastName: String, _ note: String, _ postbox: Postbox) -> Signal<Never, AddContactError> {
        guard id != refusing else { return .fail(.generic) }
        return postbox.transaction { transaction in
            guard let user = transaction.getPeer(id) as? TelegramUser else { return }
            transaction.updatePeersInternal([user.withUpdatedNames(firstName: firstName, lastName: lastName)]) { $1 }
            transaction.replaceContactPeerIds(transaction.getContactPeerIds().union([id]))
            setStatus(transaction, id) { $0.flags = [] }
            if !note.isEmpty { transaction.updatePeerCachedData(peerIds: [id]) { ($1 as? CachedUserData)?.withUpdatedNote(.init(text: note, entities: [])) ?? $1 } }
        } |> delay(0.3, queue: .mainQueue()) |> castError(AddContactError.self) |> ignoreValues
    }
}
