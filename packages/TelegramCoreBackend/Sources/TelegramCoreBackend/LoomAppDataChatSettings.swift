import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

protocol LoomChatSettingsRequests {
    func discussionCandidates() -> Signal<[Peer], NoError>
    func upgradeGroup(_ id: PeerId) -> Signal<PeerId, ConvertGroupToSupergroupError>
    func setHistoryVisible(_ id: PeerId, _ isVisible: Bool) -> Signal<Void, ChannelHistoryAvailabilityError>
    func setDiscussion(_ channel: PeerId, _ group: PeerId?) -> Signal<Bool, ChannelDiscussionGroupError>
    func setReactions(_ id: PeerId, _ settings: PeerReactionSettings) -> Signal<Never, UpdatePeerAllowedReactionsError>
}

extension TelegramEngine.Peers: LoomChatSettingsRequests {
    func discussionCandidates() -> Signal<[Peer], NoError> {
        availableGroupsForChannelDiscussion() |> map { $0.map { $0._asPeer() } } |> `catch` { _ in .single([]) }
    }

    func upgradeGroup(_ id: PeerId) -> Signal<PeerId, ConvertGroupToSupergroupError> { convertGroupToSupergroup(peerId: id) }

    func setHistoryVisible(_ id: PeerId, _ isVisible: Bool) -> Signal<Void, ChannelHistoryAvailabilityError> {
        updateChannelHistoryAvailabilitySettingsInteractively(peerId: id, historyAvailableForNewMembers: isVisible)
    }

    func setDiscussion(_ channel: PeerId, _ group: PeerId?) -> Signal<Bool, ChannelDiscussionGroupError> { updateGroupDiscussionForChannel(channelId: channel, groupId: group) }

    func setReactions(_ id: PeerId, _ settings: PeerReactionSettings) -> Signal<Never, UpdatePeerAllowedReactionsError> { updatePeerReactionSettings(peerId: id, reactionSettings: settings) }
}

enum LoomAppDataChatSettings {
    struct LinkFailure: Error, Equatable {
        let reason: String
        let group: PeerId?

        var value: Value { ["reason": .string(reason), "group": .string(group.map { String($0.toInt64()) } ?? "")] }
    }

    static func historyVisibility(_ view: PeerView) -> Value {
        let data = view.cachedData as? CachedChannelData, channel = peerViewMainPeer(view) as? TelegramChannel
        return ["visible": .bool(data?.flags.contains(.preHistoryEnabled) ?? false), "title": .string(channel?.title ?? ""), "linked": .bool(linked(view) != nil),
                "canUnlink": .bool(channel?.adminRights != nil && channel?.hasPermission(.pinMessages) == true)]
    }

    static func candidates(_ groups: [Peer], isVisible: (PeerId) -> Bool) -> LoomAppDataUpdate {
        let shown = groups.filter { isVisible($0.id) }
        return LoomAppDataUpdate(.list(shown.map { .string(String($0.id.toInt64())) }), native: shown)
    }

    static func discussionLink(_ view: PeerView, isVisible: (PeerId) -> Bool) -> LoomAppDataUpdate {
        let main = peerViewMainPeer(view) as? TelegramChannel, peer = linked(view).flatMap { isVisible($0) ? view.peers[$0] : nil }, other = peer as? TelegramChannel
        var isBroadcast = false
        if case .broadcast? = other?.info { isBroadcast = true }
        return LoomAppDataUpdate(["id": .string(peer.map { String($0.id.toInt64()) } ?? ""), "channel": .bool(isBroadcast), "mainCanPin": .bool(main?.hasPermission(.pinMessages) ?? false),
                                  "linkedCanPin": .bool(other?.hasPermission(.pinMessages) ?? false)], native: peer.map { [$0] })
    }

    static func availableReactions(_ available: AvailableReactions?) -> LoomAppDataUpdate {
        guard let available else { return LoomAppDataUpdate(.null) }
        let items = available.reactions.map { item -> Value in
            let id: String, reaction: Value
            switch item.value {
            case let .builtin(emoji): (id, reaction) = (emoji, ["builtin": .string(emoji)])
            case let .custom(file): (id, reaction) = ("custom:\(file)", ["custom": .string(String(file))])
            case .stars: (id, reaction) = ("stars", ["stars": true])
            }
            return ["id": .string(id), "title": .string(item.title), "isEnabled": .bool(item.isEnabled), "isPremium": .bool(item.isPremium), "fileId": .string(String(item.activateAnimation.fileId.id)), "reaction": reaction]
        }
        return LoomAppDataUpdate(.list(items), native: available.reactions.map { $0.activateAnimation._parse() })
    }

    static func reaction(_ value: Value) -> MessageReaction.Reaction? {
        guard case let .record(fields) = value else { return nil }
        if case let .string(emoji)? = fields["builtin"] { return .builtin(emoji) }
        if let custom = fields["custom"]?.asInt { return .custom(Int64(custom)) }
        if let custom = fields["custom"]?.asString.flatMap(Int64.init), custom != 0 { return .custom(custom) }
        return fields["stars"] == true ? .stars : nil
    }

    static func reactions(_ fields: LoomRecord) -> PeerReactionSettings? {
        let allowed: PeerAllowedReactions
        switch fields["allowed"] {
        case .string("all")?: allowed = .all
        case .string("empty")?: allowed = .empty
        case let .list(items)?: allowed = .limited(items.compactMap(reaction))
        default: return nil
        }
        var stars: Bool?
        if case let .bool(isAllowed)? = fields["starsAllowed"] { stars = isAllowed }
        return PeerReactionSettings(allowedReactions: allowed, maxReactionCount: fields["maxReactionCount"]?.asInt.flatMap(Int32.init(exactly:)), starsAllowed: stars)
    }

    static func link(_ channel: PeerId, to group: PeerId?, showsHistory: Bool, _ requests: LoomChatSettingsRequests) -> Signal<Bool, LinkFailure> {
        func update(_ group: PeerId?) -> Signal<Bool, LinkFailure> {
            requests.setDiscussion(channel, group) |> mapError { error -> LinkFailure in
                switch error {
                case .groupHistoryIsCurrentlyPrivate: return LinkFailure(reason: "privateHistory", group: group)
                case .hasNotPermissions: return LinkFailure(reason: "noPermission", group: group)
                default: return LinkFailure(reason: "error", group: group)
                }
            }
        }
        guard let group else { return update(nil) }
        if group.namespace == Namespaces.Peer.CloudGroup {
            return requests.upgradeGroup(group) |> mapError { LinkFailure(reason: $0 == .tooManyChannels ? "channelLimit" : "error", group: group) } |> mapToSignal(update)
        }
        guard showsHistory else { return update(group) }
        return requests.setHistoryVisible(group, true) |> mapError { LinkFailure(reason: $0 == .hasNotPermissions ? "noPermission" : "error", group: group) } |> mapToSignal { update(group) }
    }

    static func unlink(_ view: Signal<PeerView, NoError>, _ requests: LoomChatSettingsRequests) -> Signal<Bool, ChannelDiscussionGroupError> {
        view |> take(1) |> castError(ChannelDiscussionGroupError.self) |> mapToSignal { view in
            linked(view).map { requests.setDiscussion($0, nil) } ?? .fail(.generic)
        }
    }

    static func reason(_ error: ConvertGroupToSupergroupError) -> String { error == .tooManyChannels ? "tooManyChannels" : "failed" }

    static func reason(_ error: UpdatePeerAllowedReactionsError) -> String { error == .boostRequired ? "boostRequired" : "failed" }

    static func allowed(_ data: CachedPeerData?) -> PeerAllowedReactions? { ((data as? CachedGroupData)?.reactionSettings.knownValue ?? (data as? CachedChannelData)?.reactionSettings.knownValue)?.allowedReactions }

    private static func linked(_ view: PeerView) -> PeerId? {
        guard case let .known(id)? = (view.cachedData as? CachedChannelData)?.linkedDiscussionPeerId else { return nil }
        return id
    }
}
