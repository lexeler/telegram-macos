import Postbox
import TelegramCore

public enum PeerDisplayRule {
    public static func title(_ peer: Peer) -> String { title(peer, other: { _ in nil }) }

    public static func title(_ peer: Peer, other: (Peer) -> String?) -> String {
        if let user = peer as? TelegramUser {
            if user.id.isAnonymousSavedMessages { return L.chatList.authorHidden }
            if user.firstName == nil && user.lastName == nil { return L.peer.deletedUser }
            let name = user.joinedDisplayName
            if !name.isEmpty { return name }
            return user.phone.flatMap { $0.isEmpty ? nil : $0 } ?? " "
        }
        let title = rawNonUserTitle(peer)
        if !title.isEmpty { return title }
        return other(peer) ?? " "
    }

    public static func raw(_ peer: Peer) -> String {
        (peer as? TelegramUser)?.joinedDisplayName ?? rawNonUserTitle(peer)
    }

    public static func compact(_ peer: Peer) -> String { compact(peer, other: { _ in nil }) }

    public static func compact(_ peer: Peer, other: (Peer) -> String?) -> String {
        guard let user = peer as? TelegramUser else { return title(peer, other: other) }
        if user.id.isAnonymousSavedMessages { return L.chatList.authorHidden }
        if let firstName = user.firstName, !firstName.isEmpty { return firstName }
        if let lastName = user.lastName, !lastName.isEmpty { return lastName }
        if let phone = user.phone, !phone.isEmpty { return phone }
        return (user.firstName == nil && user.lastName == nil) ? L.peer.deletedUser : " "
    }

    private static func rawNonUserTitle(_ peer: Peer) -> String {
        switch peer {
        case let group as TelegramGroup: return group.title
        case let channel as TelegramChannel: return channel.title
        case let community as TelegramCommunity: return community.title
        default: return ""
        }
    }
}

private extension TelegramUser {
    var joinedDisplayName: String {
        [firstName, lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
