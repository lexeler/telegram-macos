import Postbox
import TelegramCore

extension Peer {
    public var displayTitle: String {
        if let user = self as? TelegramUser {
            if user.id.isAnonymousSavedMessages { return L.chatList.authorHidden }
            if user.firstName == nil && user.lastName == nil { return L.peer.deletedUser }
            let name = user.joinedDisplayName
            if !name.isEmpty { return name }
            return user.phone.flatMap { $0.isEmpty ? nil : $0 } ?? " "
        }
        let title = rawNonUserDisplayTitle
        if !title.isEmpty { return title }
        if let filter = self as? TelegramFilterCategory, let folder = filter.displayTitle, !folder.isEmpty { return folder }
        if let repost = self as? TelegramStoryRepostPeerObject { return repost.displayTitle ?? "" }
        return " "
    }

    public var rawDisplayTitle: String {
        (self as? TelegramUser)?.joinedDisplayName ?? rawNonUserDisplayTitle
    }

    private var rawNonUserDisplayTitle: String {
        switch self {
        case let group as TelegramGroup: return group.title
        case let channel as TelegramChannel: return channel.title
        case let community as TelegramCommunity: return community.title
        default: return ""
        }
    }

    public var compactDisplayTitle: String {
        guard let user = self as? TelegramUser else { return displayTitle }
        if user.id.isAnonymousSavedMessages { return L.chatList.authorHidden }
        if let firstName = user.firstName, !firstName.isEmpty { return firstName }
        if let lastName = user.lastName, !lastName.isEmpty { return lastName }
        if let phone = user.phone, !phone.isEmpty { return phone }
        return (user.firstName == nil && user.lastName == nil) ? L.peer.deletedUser : " "
    }
}

private extension TelegramUser {
    var joinedDisplayName: String {
        if let firstName, let lastName { return firstName + " " + lastName }
        return firstName ?? lastName ?? ""
    }
}
