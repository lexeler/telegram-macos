import Postbox
import TelegramCore

/// The one rule for the name a person sees for a user, group, channel or community.
/// Everything that writes such a name (the Mac chat list and menus, the documents of the Linux and Windows app) asks here.
public enum PeerDisplayRule {
    /// The title as the chat list shows it. `other` names the peers that only the caller knows (folders, story reposts);
    /// it is asked when a peer has no title of its own, and nil means "no name for it either".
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

    /// The name without any fallback: what the account itself carries.
    public static func raw(_ peer: Peer) -> String {
        (peer as? TelegramUser)?.joinedDisplayName ?? rawNonUserTitle(peer)
    }

    /// The short form of the name (first name, else last name, else phone); groups and channels keep their title.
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
    /// First and last name with a single space between the parts that exist; an empty part adds no space.
    var joinedDisplayName: String {
        [firstName, lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
