import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension Value {
    static func optionalString(_ value: String?) -> Value { value.map(Value.string) ?? .null }
    static func integer<T: BinaryInteger>(_ value: T) -> Value { .int(Int(value)) }
    static func optionalInt<T: BinaryInteger>(_ value: T?) -> Value { value.map(integer) ?? .null }
    static func peerKey(_ id: PeerId) -> Value { .string(String(id.toInt64())) }
}

struct LoomAppDataRecords {
    typealias MemberPage = (participants: [RenderedChannelParticipant], loading: Bool, more: Bool)

    let accountPeerId: PeerId, avatarName: (PeerId) -> String
    var entityRecords: ([MessageTextEntity], [MediaId: Media]) -> Value = { _, _ in .list([]) }
    static func peerId(_ value: Value) -> PeerId? { peerId(value.text) }
    static func peerId(_ value: String) -> PeerId? {
        guard let packed = Int64(value), (0..<(1 << 59)).contains(packed) else { return nil }
        return PeerId(packed)
    }
    func peer(_ peer: EnginePeer, presence: EnginePeer.Presence?, contact: Bool = false, enrich: (inout LoomRecord) -> Void = { _ in }) -> Value {
        var kind = "user", firstName = "", lastName = "", title = "", phone = "", isUser = false, directMessages = false, paidMessageStars: Value = .null
        var monoforumId: Value = .null
        switch peer {
        case let .user(user):
            (isUser, kind, firstName, lastName) = (true, user.botInfo == nil ? "user" : "bot", user.firstName ?? "", user.lastName ?? "")
            (title, phone) = ([firstName, lastName].filter { !$0.isEmpty }.joined(separator: " "), user.phone ?? "")
        case let .legacyGroup(group): (kind, title) = ("group", group.title)
        case let .channel(channel): (kind, title, directMessages) = ("group", channel.title, channel.linkedMonoforumId != nil)
            if case let .broadcast(info) = channel.info { (kind, directMessages) = ("channel", directMessages && info.flags.contains(.hasMonoforum)) }
            paidMessageStars = channel.sendPaidMessageStars.map { .integer($0.value) } ?? .null
            monoforumId = channel.linkedMonoforumId.map { .peerKey($0) } ?? .null
        case let .community(community): (kind, title) = ("community", community.title)
        case .secretChat: kind = "secret"
        }
        let usernames = peer.usernames.filter { $0.flags.contains(.isActive) }.map { Value.string($0.username) }
        var fields: LoomRecord = ["avatar": .string(avatarName(peer.id)), "directMessages": .bool(directMessages), "paidMessageStars": paidMessageStars,
                                  "deleted": .bool(isUser && firstName.isEmpty && lastName.isEmpty), "emojiStatus": .bool(peer.emojiStatus != nil),
                                  "fake": .bool(peer.isFake), "firstName": .string(firstName), "id": .peerKey(peer.id),
                                  "isSelf": .bool(peer.id == accountPeerId), "kind": .string(kind), "lastName": .string(lastName),
                                  "monoforumId": monoforumId, "phone": .string(phone), "photo": .bool(peer.largeProfileImage != nil),
                                  "premium": .bool(peer.isPremium), "presence": isUser ? LoomAppDataRecords.presence(presence) : .null,
                                  "scam": .bool(peer.isScam), "title": .string(title), "username": .string(peer.addressName ?? ""),
                                  "usernames": .list(usernames), "verificationIcon": .bool(peer.verificationIconFileId != nil), "verified": .bool(peer.isVerified)]
        enrich(&fields)
        if contact {
            fields["hasEmojiStatus"] = .bool(peer._asPeer().emojiStatus != nil)
            fields["hasVerificationIcon"] = .bool(peer._asPeer().verificationIconFileId != nil)
            if presence == nil { fields["presence"] = .null }
        }
        return .record(fields)
    }
    static func presence(_ presence: EnginePeer.Presence?) -> Value {
        guard let presence else { return .record(["status": "longAgo", "at": 0]) }
        let status: String
        var at = Int(presence.lastActivity)
        switch presence.status {
        case let .present(until): (status, at) = (until >= Int32(Date().timeIntervalSince1970) ? "online" : "offline", Int(until))
        case let .recently(hidden):
            status = "recently"
            if hidden { at = 0 }
        case let .lastWeek(hidden):
            status = "lastWeek"
            if hidden { at = 0 }
        case let .lastMonth(hidden):
            status = "lastMonth"
            if hidden { at = 0 }
        case .longTimeAgo: status = "longAgo"
        }
        return ["status": .string(status), "at": .int(at)]
    }
    static func ban(_ participant: ChannelParticipant?, visible: (PeerId) -> Bool) -> Value {
        guard case let .member(_, _, _, info?, _, _) = participant else { return .null }
        return .record(["flags": .integer(info.rights.flags.rawValue), "until": .integer(info.rights.untilDate),
                        "by": visible(info.restrictedBy) ? .peerKey(info.restrictedBy) : .null, "at": .integer(info.timestamp)])
    }
    func banned(_ page: MemberPage, limit: Int, visible: (PeerId) -> Bool) -> Value {
        .record(["loading": .bool(page.loading), "more": .bool(limit < LoomAppData.maxPeerList && (page.more || page.participants.count > limit)),
            "members": .list(page.participants.prefix(limit).compactMap { item in
                guard visible(item.peer.id) else { return nil }
                var invitedAt: Value = .null, ban: ChannelParticipantBannedInfo?
                if case let .member(_, date, _, info, _, _) = item.participant { (invitedAt, ban) = (.int(Int(date)), info) }
                let author = ban.flatMap { visible($0.restrictedBy) ? item.peers[$0.restrictedBy] : nil }
                var botAccess: Value = .null
                if case let .user(user) = item.peer, let botInfo = user.botInfo { botAccess = .bool(botInfo.flags.contains(.hasAccessToChatHistory)) }
                return [ "peer": peer(item.peer, presence: item.presences[item.peer.id].map(EnginePeer.Presence.init)),
                    "bannedBy": author.map { peer($0, presence: nil) } ?? .null, "blocked": .bool(ban?.rights.flags.contains(.banReadMessages) == true),
                    "botAccess": botAccess, "invitedAt": invitedAt, "ban": Self.ban(item.participant, visible: visible)]
            })])
    }
    static func permissions(_ peer: EnginePeer?) -> Value {
        let defaults: TelegramChatBannedRights?
        var isForum = false, isGroup = false, isChannel = false, canBan = false
        switch peer {
        case let .channel(channel)?: (defaults, isChannel, canBan) = (channel.defaultBannedRights, true, channel.hasPermission(.banMembers))
            isForum = channel.flags.contains(.isForum)
            if case .group = channel.info { isGroup = true }
        case let .legacyGroup(group)?: (defaults, isGroup) = (group.defaultBannedRights, true)
        case nil: return .null
        default: defaults = nil
        }
        return [ "defaults": defaults.map { .integer($0.flags.rawValue) } ?? .null,
            "isForum": .bool(isForum), "isGroup": .bool(isGroup), "isChannel": .bool(isChannel), "canBan": .bool(canBan)]
    }
    static func moderation(_ id: PeerId, engine: TelegramEngine) -> Signal<Value, NoError> {
        typealias Item = TelegramEngine.EngineData.Item
        return engine.data.subscribe(Item.Peer.Peer(id: id), Item.Peer.CachedData(id: id), Item.Configuration.Limits(), Item.Configuration.App()) |> map { peer, cached, limits, config in
            let paid = { (key: String, fallback: Int) in (config.data?[key] as? Double).flatMap(Int.init(exactly:)) ?? fallback }
            return moderation(peer?._asPeer(), cachedData: cached, maxMembers: Int(limits.maxSupergroupMemberCount),
                maxStars: paid("stars_paid_message_amount_max", 10000), commissionPermille: paid("stars_paid_message_commission_permille", 850))
        } |> distinctUntilChanged
    }
    static func upgrading(_ id: PeerId, convert: (PeerId) -> Signal<PeerId, ConvertGroupToSupergroupError>,
                          _ operation: @escaping (PeerId) -> Signal<Void, ConvertGroupToSupergroupError>) -> Signal<PeerId?, ConvertGroupToSupergroupError> {
        guard id.namespace == Namespaces.Peer.CloudGroup else { return operation(id) |> map { _ in nil } }
        return convert(id) |> mapToSignal { upgraded in operation(upgraded) |> mapToSignal { _ in .complete() } |> then(.single(Optional(upgraded))) }
    }
    static func moderation(_ peer: Peer?, cachedData: CachedPeerData?, maxMembers: Int, maxStars: Int, commissionPermille: Int) -> Value {
        let channel = peer as? TelegramChannel, defaults: TelegramChatBannedRights?
        if let channel, cachedData is CachedChannelData { defaults = channel.defaultBannedRights } else if let group = peer as? TelegramGroup, cachedData is CachedGroupData {
            defaults = group.defaultBannedRights
        } else { defaults = nil }
        guard let peer, let defaults else { return .null }
        var fields: [String: Value] = ["kind": .string(channel != nil ? "channel" : "group"), "isForum": .bool(channel?.flags.contains(.isForum) == true),
            "isPublic": .bool(peer.addressName != nil), "defaultFlags": .integer(defaults.flags.rawValue),
            "maxStars": .int(maxStars), "commissionPermille": .int(commissionPermille)]
        if let channel, let cached = cachedData as? CachedChannelData {
            fields["gigagroup"] = .bool(channel.flags.contains(.isGigagroup))
            fields["isCreator"] = .bool(channel.flags.contains(.isCreator))
            fields["memberCount"] = .optionalInt(cached.participantsSummary.memberCount)
            fields["maxSupergroupMembers"] = .int(maxMembers)
            fields["paidMessagesAvailable"] = .bool(cached.flags.contains(.paidMessagesAvailable))
            fields["price"] = channel.sendPaidMessageStars.map { .integer($0.value) } ?? .null
            fields["slowMode"] = .int(Int(cached.slowModeTimeout ?? 0))
            fields["boosters"] = .optionalInt(cached.boostsToUnrestrict)
            fields["kickedCount"] = .optionalInt(cached.participantsSummary.kickedCount)
        }
        return .record(fields)
    }
}
