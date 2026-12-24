import LoomCore
import Postbox
import TelegramCore

struct BotPeerRequest {
    typealias Right = (id: String, flag: TelegramChatAdminRightsFlags)

    static let rights: [Right] = [
        ("changeInfo", .canChangeInfo), ("postMessages", .canPostMessages), ("manageDirect", .canManageDirect), ("editMessages", .canEditMessages), ("deleteMessages", .canDeleteMessages),
        ("postStories", .canPostStories), ("editStories", .canEditStories), ("deleteStories", .canDeleteStories), ("banUsers", .canBanUsers), ("inviteUsers", .canInviteUsers), ("manageWelcomeMessages", .canManageWelcomeMessages),
        ("pinMessages", .canPinMessages), ("addAdmins", .canAddAdmins), ("anonymous", .canBeAnonymous), ("manageCalls", .canManageCalls), ("manageTopics", .canManageTopics),
    ]

    let type: ReplyMarkupButtonRequestPeerType
    let limit: Int32

    var title: String {
        switch type {
        case let .user(user):
            if user.isBot == true { return limit > 1 ? "ChoosePeer.Title.Bot.Multiple" : "ChoosePeer.Title.Bot" }
            return limit > 1 ? "ChoosePeer.Title.User.Multiple" : "ChoosePeer.Title.User"
        case .group: return "ChoosePeer.Title.Group"
        case .channel: return "ChoosePeer.Title.Channel"
        case .createBot: return ""
        }
    }

    var hasRequirements: Bool {
        switch type {
        case .createBot: return false
        case let .user(user): return user.isPremium != nil
        case let .group(group): return group.userAdminRights != nil || group.isForum != nil || group.isCreator || group.hasUsername != nil
        case let .channel(channel): return channel.userAdminRights != nil || channel.isCreator || channel.hasUsername != nil
        }
    }

    func requirements(_ name: (Right, _ isGroup: Bool) -> String) -> Value {
        func flag(_ value: Bool?) -> Value { value.map(Value.bool) ?? .null }
        func names(_ required: TelegramChatAdminRights?, isGroup: Bool) -> Value {
            .list(Self.rights.filter { required?.rights.contains($0.flag) == true }.map { .string(name($0, isGroup)) })
        }
        switch type {
        case .createBot: return ["kind": "createBot", "adminRights": []]
        case let .user(user): return ["kind": "user", "isPremium": flag(user.isPremium), "adminRights": []]
        case let .group(group):
            return ["kind": "group", "hasUsername": flag(group.hasUsername), "isCreator": .bool(group.isCreator), "isForum": flag(group.isForum), "adminRights": names(group.userAdminRights, isGroup: true)]
        case let .channel(channel):
            return ["kind": "channel", "hasUsername": flag(channel.hasUsername), "isCreator": .bool(channel.isCreator), "adminRights": names(channel.userAdminRights, isGroup: false)]
        }
    }

    func allows(_ peer: Peer) -> Bool {
        switch type {
        case .createBot: return false
        case let .user(wanted):
            guard let user = peer as? TelegramUser, !user.isDeleted, (user.botInfo != nil) == (wanted.isBot ?? false) else { return false }
            return wanted.isPremium.map { $0 == user.isPremium } ?? true
        case let .group(wanted):
            guard let access = Access(peer), access.isGroup, !wanted.isCreator || access.isOwner, wanted.isForum.map({ $0 == peer.isForum }) ?? true, !wanted.botParticipant || access.addsMembers else { return false }
            return access.fits(username: wanted.hasUsername, rights: wanted.userAdminRights)
        case let .channel(wanted):
            guard let access = Access(peer), !access.isGroup, !wanted.isCreator || access.isOwner else { return false }
            return access.fits(username: wanted.hasUsername, rights: wanted.userAdminRights)
        }
    }

    private struct Access {
        let isGroup: Bool
        let isOwner: Bool
        let addsMembers: Bool
        private let isPublic: Bool
        private let held: TelegramChatAdminRightsFlags

        init?(_ peer: Peer) {
            isPublic = peer.addressName?.isEmpty == false
            if let group = peer as? TelegramGroup {
                (isGroup, addsMembers) = (true, !group.hasBannedPermission(.banAddMembers))
                switch group.role {
                case .creator: (isOwner, held) = (true, [])
                case let .admin(rights, _): (isOwner, held) = (false, rights.rights)
                case .member: (isOwner, held) = (false, [])
                }
            } else if let channel = peer as? TelegramChannel, !channel.isMonoForum {
                if case .group = channel.info { isGroup = true } else { isGroup = false }
                (isOwner, held) = (channel.flags.contains(.isCreator), channel.adminRights?.rights ?? [])
                addsMembers = channel.hasPermission(.inviteMembers) || held.contains(.canInviteUsers)
            } else {
                return nil
            }
        }

        func fits(username: Bool?, rights: TelegramChatAdminRights?) -> Bool {
            guard username.map({ $0 == isPublic }) ?? true else { return false }
            let missing = rights?.rights.subtracting(held) ?? []
            return isOwner ? !missing.contains(.canBeAnonymous) : missing.isEmpty && (rights == nil || !held.isEmpty)
        }
    }
}
