import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSampleModerators: ClientModerators {
    private let postbox: Postbox
    private let own: PeerId
    private let peers: ClientSamplePeers
    private var bans: [PeerId: [ChannelParticipant]] = ClientSampleChannels.bans

    init(_ postbox: Postbox, own: PeerId, peers: ClientSamplePeers) { (self.postbox, self.own, self.peers) = (postbox, own, peers) }

    private func rendered(_ participants: [ChannelParticipant]) -> Signal<[RenderedChannelParticipant], NoError> {
        postbox.transaction { transaction in
            participants.compactMap { participant in
                guard let peer = transaction.getPeer(participant.peerId) else { return nil }
                var known = [peer.id: EnginePeer(peer)]
                if case let .member(_, _, _, ban?, _, _) = participant, let author = transaction.getPeer(ban.restrictedBy) { known[author.id] = EnginePeer(author) }
                return RenderedChannelParticipant(participant: participant, peer: EnginePeer(peer), peers: known, presences: transaction.getPeerPresence(peerId: peer.id).map { [peer.id: $0] } ?? [:])
            }
        } |> delay(0.3, queue: .mainQueue())
    }

    private static func isBanned(_ participant: ChannelParticipant) -> Bool {
        if case let .member(_, _, _, ban?, _, _) = participant { return ban.rights.flags.contains(.banReadMessages) }
        return false
    }

    private func matching(_ text: String, _ people: [RenderedChannelParticipant]) -> [RenderedChannelParticipant] { people.filter { peers.labels.person($0.peer._asPeer()).lowercased().hasPrefix(text.lowercased()) } }

    func participants(_ id: PeerId, _ list: ClientBanList, after offset: Int, limit: Int) -> Signal<[RenderedChannelParticipant]?, NoError> {
        let all = bans[id] ?? []
        switch list {
        case .restricted: return rendered(Array(all.filter { !Self.isBanned($0) }.dropFirst(offset).prefix(limit))) |> map(Optional.init)
        case .banned: return rendered(Array(all.filter(Self.isBanned).dropFirst(offset).prefix(limit))) |> map(Optional.init)
        case let .found(text): return rendered(all) |> map { [self] in matching(text, $0) }
        }
    }

    func members(_ id: PeerId, matching text: String) -> Signal<[RenderedChannelParticipant], NoError> {
        let restricted = bans[id] ?? []
        return rendered((peers.rosters[id] ?? []).map { member in restricted.first { $0.peerId == member.peerId } ?? member }) |> map { [self] in Array(matching(text, $0).prefix(200)) }
    }

    private func edit(_ id: PeerId, _ peer: @escaping (Peer) -> Peer = { $0 }, data: @escaping (CachedChannelData) -> CachedChannelData = { $0 }) -> Signal<Void, NoError> {
        postbox.transaction { transaction in
            if let known = transaction.getPeer(id) { transaction.updatePeersInternal([peer(known)]) { $1 } }
            transaction.updatePeerCachedData(peerIds: [id]) { ($1 as? CachedChannelData).map(data) ?? $1 }
        } |> delay(0.3, queue: .mainQueue())
    }

    func setDefaults(_ rights: TelegramChatBannedRights, in id: PeerId) -> Signal<Never, NoError> {
        edit(id, { ($0 as? TelegramChannel)?.withUpdatedDefaultBannedRights(rights) ?? ($0 as? TelegramGroup).map { $0.updateDefaultBannedRights(rights, version: $0.version) } ?? $0 }) |> ignoreValues
    }

    func setBoosts(_ count: Int32, in id: PeerId) -> Signal<Never, NoError> { edit(id, data: { $0.withUpdatedBoostsToUnrestrict(count == 0 ? nil : count) }) |> ignoreValues }

    func setPrice(_ stars: StarsAmount?, in id: PeerId) -> Signal<Never, NoError> { edit(id, { ($0 as? TelegramChannel)?.withUpdatedSendPaidMessageStars(stars) ?? $0 }) |> ignoreValues }

    func setSlowMode(_ seconds: Int32, in id: PeerId) -> Signal<Void, ConvertGroupToSupergroupError> { edit(id, data: { $0.withUpdatedSlowModeTimeout(seconds) }) |> castError(ConvertGroupToSupergroupError.self) }

    func restrict(_ person: PeerId, _ rights: TelegramChatBannedRights, in id: PeerId) -> Signal<RenderedChannelParticipant?, ConvertGroupToSupergroupError> {
        let old = bans[id]?.first { $0.peerId == person }
        let ban = rights.flags.isEmpty ? nil : ChannelParticipantBannedInfo(rights: rights, restrictedBy: own, timestamp: Int32(Date().timeIntervalSince1970), isMember: !rights.flags.contains(.banReadMessages))
        let changed = ChannelParticipant.member(id: person, invitedAt: Int32(Date().timeIntervalSince1970), adminInfo: nil, banInfo: ban, rank: nil, subscriptionUntilDate: nil)
        bans[id] = (ban == nil ? [] : [changed]) + (bans[id] ?? []).filter { $0.peerId != person }
        if Self.isBanned(changed) { peers.rosters[id]?.removeAll { $0.peerId == person } }
        let kicked = (Self.isBanned(changed) ? 1 : 0) - (old.map(Self.isBanned) == true ? 1 : 0)
        let counted = edit(id, data: { $0.withUpdatedParticipantsSummary($0.participantsSummary.withUpdatedKickedCount(max(0, ($0.participantsSummary.kickedCount ?? 0) + Int32(kicked)))) })
        return combineLatest(counted, rendered([changed])) |> map { $1.first } |> castError(ConvertGroupToSupergroupError.self)
    }

    func upgrade(_ id: PeerId) -> Signal<PeerId, ConvertGroupToSupergroupError> {
        postbox.transaction { transaction -> (PeerId, [ChannelParticipant])? in
            guard let group = transaction.getPeer(id) as? TelegramGroup else { return nil }
            let members = (transaction.getPeerCachedData(peerId: id) as? CachedGroupData)?.participants?.participants ?? []
            let channel = ClientSampleChannels.upgraded(group)
            transaction.updatePeersInternal([channel]) { $1 }
            transaction.updatePeerCachedData(peerIds: [channel.id]) { _, _ in CachedChannelData().withUpdatedParticipantsSummary(CachedChannelParticipantsSummary(memberCount: Int32(members.count), adminCount: 1, bannedCount: 0, kickedCount: 0)) }
            return (channel.id, members.map { ChannelParticipant.member(id: $0.peerId, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil) })
        } |> delay(0.3, queue: .mainQueue()) |> castError(ConvertGroupToSupergroupError.self) |> mapToSignal { [self] made in
            guard let (id, members) = made else { return .fail(.generic) }
            peers.rosters[id] = members
            return .single(id)
        }
    }
}
