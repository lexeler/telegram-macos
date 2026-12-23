import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSampleChatSettings: LoomChatSettingsRequests {
    static let talk = ClientSampleChannels.group(11, "Cloud Talk"), tape = basic(12, "String and Tape")
    static let reactions = AvailableReactions(hash: 0, reactions: zip(ClientReactions.usual, ["Thumbs Up", "Thumbs Down", "Red Heart", "Fire", "Smiling Face with Hearts", "Clapping Hands", "Beaming Face"]).enumerated().map { index, item in
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: Int64(9500 + index)), partialReference: nil, resource: LocalFileMediaResource(fileId: Int64(9500 + index)), previewRepresentations: [], videoThumbnails: [],
                                     immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [], alternativeRepresentations: [])
        return AvailableReactions.Reaction(isEnabled: true, isPremium: false, value: .builtin(item.0), title: item.1, staticIcon: file, appearAnimation: file, selectAnimation: file, activateAnimation: file, effectAnimation: file, aroundAnimation: nil, centerAnimation: nil)
    })

    static let fresh = CachedChannelData().withUpdatedFlags(.preHistoryEnabled).withUpdatedLinkedDiscussionPeerId(.known(nil)).withUpdatedReactionSettings(.known(everything))
    static let everything = PeerReactionSettings(allowedReactions: .all, maxReactionCount: nil, starsAllowed: nil)

    private let postbox: Postbox

    init(_ postbox: Postbox) { self.postbox = postbox }

    static func basic(_ id: Int64, _ title: String) -> TelegramGroup {
        TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(id)), title: title, photo: [], participantCount: 3, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil,
                      migrationReference: nil, creationDate: 0, version: 1)
    }

    private func answer<T, E>(_ change: @escaping (Transaction) -> Signal<T, E>) -> Signal<T, E> {
        postbox.transaction { change($0) } |> delay(0.3, queue: .mainQueue()) |> castError(E.self) |> mapToSignal { $0 }
    }

    private static func edit(_ transaction: Transaction, _ id: PeerId, _ change: @escaping (CachedChannelData) -> CachedChannelData) {
        transaction.updatePeerCachedData(peerIds: [id]) { change($1 as? CachedChannelData ?? CachedChannelData()) }
    }

    func discussionCandidates() -> Signal<[Peer], NoError> {
        postbox.transaction { transaction -> [Peer] in
            let own: [Peer] = [Self.talk, Self.tape].filter { transaction.getPeer($0.id) == nil }
            transaction.updatePeersInternal(own) { $1 }
            if own.contains(where: { $0.id == Self.talk.id }) { Self.edit(transaction, Self.talk.id) { _ in Self.fresh } }
            return [ClientSampleChannels.club.id, Self.talk.id, Self.tape.id].compactMap { transaction.getPeer($0) }.filter { ($0 as? TelegramGroup)?.migrationReference == nil }
        } |> delay(0.3, queue: .mainQueue())
    }

    func upgradeGroup(_ id: PeerId) -> Signal<PeerId, ConvertGroupToSupergroupError> {
        answer { transaction in
            guard let group = transaction.getPeer(id) as? TelegramGroup, group.migrationReference == nil else { return .fail(.generic) }
            let made = ClientSampleChannels.group(id.id._internalGetInt64Value() + 100, group.title)
            let left = TelegramGroup(id: id, title: group.title, photo: group.photo, participantCount: group.participantCount, role: group.role, membership: group.membership, flags: group.flags, defaultBannedRights: group.defaultBannedRights,
                                     migrationReference: TelegramGroupToChannelMigrationReference(peerId: made.id, accessHash: 0), creationDate: group.creationDate, version: group.version + 1)
            transaction.updatePeersInternal([made, left]) { $1 }
            Self.edit(transaction, made.id) { _ in Self.fresh }
            return .single(made.id)
        }
    }

    func setHistoryVisible(_ id: PeerId, _ isVisible: Bool) -> Signal<Void, ChannelHistoryAvailabilityError> {
        answer { transaction in
            Self.edit(transaction, id) { $0.withUpdatedFlags(isVisible ? $0.flags.union(.preHistoryEnabled) : $0.flags.subtracting(.preHistoryEnabled)) }
            return .single(())
        }
    }

    func setDiscussion(_ channel: PeerId, _ group: PeerId?) -> Signal<Bool, ChannelDiscussionGroupError> {
        answer { transaction in
            func data(_ id: PeerId) -> CachedChannelData? { transaction.getPeerCachedData(peerId: id) as? CachedChannelData }
            if let group, data(group)?.flags.contains(.preHistoryEnabled) != true { return .fail(.groupHistoryIsCurrentlyPrivate) }
            for id in [channel, group].compactMap({ $0 }) {
                if case let .known(other?)? = data(id)?.linkedDiscussionPeerId { Self.edit(transaction, other) { $0.withUpdatedLinkedDiscussionPeerId(.known(nil)) } }
            }
            Self.edit(transaction, channel) { $0.withUpdatedLinkedDiscussionPeerId(.known(group)) }
            if let group { Self.edit(transaction, group) { $0.withUpdatedLinkedDiscussionPeerId(.known(channel)) } }
            return .single(true)
        }
    }

    func setReactions(_ id: PeerId, _ settings: PeerReactionSettings) -> Signal<Never, UpdatePeerAllowedReactionsError> {
        answer { transaction -> Signal<Void, UpdatePeerAllowedReactionsError> in
            transaction.updatePeerCachedData(peerIds: [id]) { ($1 as? CachedGroupData)?.withUpdatedReactionSettings(.known(settings)) ?? ($1 as? CachedChannelData)?.withUpdatedReactionSettings(.known(settings)) ?? $1 }
            return .single(())
        } |> ignoreValues
    }
}
