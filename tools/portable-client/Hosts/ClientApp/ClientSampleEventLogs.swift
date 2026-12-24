import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSampleEventLogs: ClientEventLogs {
    typealias Event = (minutes: Int32, author: Peer, kind: AdminLogEventsFlags, action: AdminLogEventAction)

    static let page = 14

    private final class Feed: ClientEventLogFeed {
        private let items: [AdminLogItem]
        private let page = Promise(ClientEventLogPage())
        private let loading = MetaDisposable()
        private var count = 0
        private var isLoading = false

        init(_ items: [AdminLogItem]) {
            self.items = items
            load()
        }

        deinit { loading.dispose() }

        var pages: Signal<ClientEventLogPage, NoError> { page.get() }

        func more() { if count < items.count { load() } }

        private func load() {
            guard !isLoading else { return }
            isLoading = true
            loading.set((Signal<Void, NoError>.single(()) |> delay(0.3, queue: .mainQueue())).start(next: { [weak self] in
                guard let self else { return }
                (isLoading, count) = (false, min(items.count, count + ClientSampleEventLogs.page))
                page.set(.single(ClientEventLogPage(items: Array(items.suffix(count)), hasMore: count < items.count, isLoaded: true)))
            }))
        }
    }

    private let own: TelegramUser

    init(_ own: PeerId) { self.own = ClientSample.accounts.map(\.peer).first { $0.id == own } ?? ClientSample.accounts[0].peer }

    func feed(_ id: PeerId, _ filter: ChannelAdminEventLogFilter) -> ClientEventLogFeed {
        let now = Int32(Date().timeIntervalSince1970), events = id == ClientSampleChannels.diary.id ? diary : club
        let items = events.enumerated().compactMap { index, event -> AdminLogItem? in
            guard !filter.events.isDisjoint(with: event.kind), filter.adminPeerIds?.contains(event.author.id) != false else { return nil }
            guard filter.query.map({ Self.text(event).localizedCaseInsensitiveContains($0) }) != false else { return nil }
            return AdminLogItem(id: Int64(index + 1), stableId: UInt32(index + 1), date: now - event.minutes * 60, peerId: event.author.id, action: event.action,
                                peers: Dictionary(uniqueKeysWithValues: ([own] + ClientSampleChannels.flyers + [ClientSampleChannels.club, ClientSampleChannels.diary] as [Peer]).map { ($0.id, $0) }))
        }
        return Feed(items)
    }

    func admins(_ id: PeerId) -> Signal<[RenderedChannelParticipant]?, NoError> {
        .single((ClientSampleChannels.rosters(own.id)[id] ?? []).compactMap { participant in
            if case .member(_, _, nil, _, _, _) = participant { return nil }
            return ([own] + ClientSampleChannels.flyers).first { $0.id == participant.peerId }.map { RenderedChannelParticipant(participant: participant, peer: EnginePeer($0)) }
        })
    }

    private static func text(_ event: Event) -> String {
        let name = event.author.debugDisplayTitle
        switch event.action {
        case let .deleteMessage(message), let .updatePinned(message?), let .sendMessage(message): return name + " " + message.text
        case let .editMessage(old, new): return name + " " + old.text + " " + new.text
        case let .changeTitle(old, new), let .changeAbout(old, new), let .changeUsername(old, new): return name + " " + old + " " + new
        default: return name
        }
    }

    private static func message(_ id: Int32, by author: Peer, in chat: Peer, _ text: String, _ media: [Media] = [], minutes: Int32) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        for peer in [author, chat] { peers[peer.id] = peer }
        return Message(stableId: 0, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 5000 + id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                       timestamp: Int32(Date().timeIntervalSince1970) - minutes * 60, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: text, attributes: [], media: media,
                       peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private var club: [Event] {
        let flyers = ClientSampleChannels.flyers, chat = ClientSampleChannels.club, owner = flyers[0], scout = flyers[1], helper = flyers[2], noisy = flyers[60]
        func message(_ id: Int32, _ author: Peer, _ text: String, _ media: [Media] = []) -> Message { Self.message(id, by: author, in: chat, text, media, minutes: 2000) }
        func photo(_ index: Int) -> TelegramMediaImage { ClientSampleChannels.photo(index) }
        func person(_ peer: TelegramUser, rights: TelegramChatAdminRightsFlags? = nil, banned: TelegramChatBannedRights? = nil, rank: String? = nil) -> RenderedChannelParticipant {
            let admin = rights.map { ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: $0), promotedBy: owner.id, canBeEditedByAccountPeer: false) }
            let ban = banned.map { ChannelParticipantBannedInfo(rights: $0, restrictedBy: helper.id, timestamp: 0, isMember: true) }
            return RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: admin, banInfo: ban, rank: rank, subscriptionUntilDate: nil), peer: EnginePeer(peer))
        }
        let until = Int32(Date().timeIntervalSince1970) + 86_400
        return [
            (2700, owner, .info, .changeTitle(prev: "Kite Group", new: "Kite Club")),
            (2690, owner, .info, .changeAbout(prev: "", new: "Open field on Saturdays, string and tape provided. Ask @mira or look for #knots")),
            (2680, owner, .info, .changePhoto(prev: ([], []), new: (photo(0).representations, []))),
            (2600, flyers[40], .join, .participantJoin),
            (2590, flyers[41], .invites, .participantJoinedViaInvite(invitation: ClientSampleChannels.invitation("kite-club"), joinedViaFolderLink: false)),
            (2500, owner, .promote, .participantToggleAdmin(prev: person(scout), new: person(scout, rights: [.canDeleteMessages, .canInviteUsers, .canPinMessages], rank: "Wind Scout"))),
            (2400, helper, .ban, .participantToggleBan(prev: person(noisy), new: person(noisy, banned: TelegramChatBannedRights(flags: [.banSendMedia, .banSendStickers, .banEmbedLinks], untilDate: until)))),
            (2300, owner, .settings, .updateDefaultBannedRights(prev: TelegramChatBannedRights(flags: [], untilDate: 0), new: TelegramChatBannedRights(flags: [.banPinMessages, .banChangeInfo], untilDate: 0))),
            (2200, owner, .settings, .updateSlowmode(previous: nil, updated: 60)),
            (2100, owner, .settings, .togglePreHistoryHidden(false)),
            (2000, owner, .settings, .changeAvailableReactions(previousValue: .all, updatedValue: .limited([.builtin("👍"), .builtin("❤️")]))),
            (1900, owner, .settings, .toggleAntiSpam(isEnabled: true)),
            (1800, owner, .settings, .changeHistoryTTL(previousValue: nil, updatedValue: 604_800)),
            (1500, flyers[42], .leave, .participantLeave),
            (1400, scout, .calls, .startGroupCall),
            (1340, scout, .calls, .endGroupCall),
            (900, scout, .pinnedMessages, .updatePinned(message(1, owner, "Saturday, ten o'clock, bring gloves"))),
            (800, scout, .editMessages, .editMessage(prev: message(2, scout, "The field opens at nine"), new: message(2, scout, "The field opens at ten, the gate is on the north side"))),
            (700, scout, .editMessages, .editMessage(prev: message(3, scout, "Last weekend", [photo(0)]), new: message(3, scout, "Last weekend, before the rain", [photo(0)]))),
            (120, helper, .deleteMessages, .deleteMessage(message(4, noisy, "Cheap kites, write me"))),
            (119, helper, .deleteMessages, .deleteMessage(message(5, noisy, "Best prices today only"))),
            (118, helper, .deleteMessages, .deleteMessage(message(6, flyers[61], "Is this allowed here?"))),
            (30, own, .deleteMessages, .deleteMessage(message(7, noisy, "", [photo(1)]))),
        ]
    }

    private var diary: [Event] {
        let chat = ClientSampleChannels.diary, helper = ClientSampleChannels.flyers[3]
        return [
            (1700, own, .info, .changeUsername(prev: "", new: "cloud_diary_sample")),
            (1600, own, .settings, .toggleSignatures(true)),
            (1500, own, .settings, .linkedPeerUpdated(previous: nil, updated: ClientSampleChannels.club)),
            (90, helper, .sendMessages, .sendMessage(Self.message(1, by: chat, in: chat, "Mostly stratus today", minutes: 90))),
            (40, helper, .deleteMessages, .deleteMessage(Self.message(2, by: chat, in: chat, "Mostly status today", minutes: 100))),
        ]
    }
}
