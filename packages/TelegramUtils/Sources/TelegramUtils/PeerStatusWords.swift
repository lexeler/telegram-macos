import Foundation
import Postbox
import Strings
import TelegramContext
import TelegramCore
import TelegramTheme

public struct PeerStatusWords {
    public let title: String
    public let status: String
    public var active = false
    public var presence: TelegramUserPresence?
}

public func peerStatusWords(for peerView: PeerView, timeDifference: () -> TimeInterval, onlineMemberCount: Int32? = nil, memberCount preciseMemberCount: Int32? = nil, expanded: Bool = false, ignoreActivity: Bool = false) -> PeerStatusWords {
    let mainPeer = peerViewMainPeer(peerView)
    let peer = (mainPeer as? TelegramChannel)?.isMonoForum == true ? peerViewMonoforumMainPeer(peerView) : mainPeer
    guard let peer else { return PeerStatusWords(title: "", status: "") }

    let title = peer.displayTitle
    func status(_ text: String, active: Bool = false, presence: TelegramUserPresence? = nil) -> PeerStatusWords {
        PeerStatusWords(title: title, status: text, active: active, presence: presence)
    }
    func memberStatus(_ text: String, onlineCount: Int) -> PeerStatusWords {
        guard onlineCount > 1 else { return status(text) }
        return status(text + ", " + L.peer.statusMemberOnline(onlineCount))
    }
    func nowTimestamp() -> Int32 {
        Int32(clamping: Int64(Date().timeIntervalSince1970))
    }

    if let user = peer as? TelegramUser {
        if let phone = user.phone, phone == "42777" || phone == "42470" || phone == "4240004" { return status(L.peer.serviceNotifications) }
        if user.id == repliesPeerId { return status(L.peer.repliesNotifications) }
        if user.flags.contains(.isSupport) { return status(L.presence.support) }
        if user.botInfo != nil {
            return status(user.subscriberCount.map { L.peer.statusUsers(Int($0)).replacingOccurrences(of: "\($0)", with: $0.formattedWithSeparator) } ?? L.presence.bot)
        }
        if let presence = peerView.peerPresences[peer.id] as? TelegramUserPresence, !ignoreActivity {
            let (text, active) = userPresenceWords(presence, timeDifference: timeDifference(), relativeTo: nowTimestamp(), expanded: expanded)
            return status(text, active: active, presence: presence)
        }
        return status(L.peer.statusRecently)
    }
    if let group = peer as? TelegramGroup {
        var onlineCount = 0
        if let participants = (peerView.cachedData as? CachedGroupData)?.participants {
            let now = nowTimestamp()
            for participant in participants.participants {
                if let presence = peerView.peerPresences[participant.peerId] as? TelegramUserPresence,
                   case .online = relativeUserPresenceStatus(presence, timeDifference: timeDifference(), relativeTo: now) {
                    onlineCount += 1
                }
            }
        }
        let count = group.participantCount
        return memberStatus(L.peer.statusMember(count).replacingOccurrences(of: "\(count)", with: count.formattedWithSeparator), onlineCount: onlineCount)
    }
    if let channel = peer as? TelegramChannel {
        guard let cachedData = peerView.cachedData as? CachedChannelData,
              let count = preciseMemberCount ?? cachedData.participantsSummary.memberCount else {
            if case .broadcast = channel.info { return status(L.peer.statusChannel) }
            return status(L.peer.statusGroup)
        }
        let label = channel.isChannel ? L.peer.statusSubscribers(Int(count)) : (count > 0 ? L.peer.statusMember(Int(count)) : L.peer.statusGroup)
        let text = label.replacingOccurrences(of: "\(count)", with: count.formattedWithSeparator)
        if case .group = channel.info {
            return memberStatus(text, onlineCount: Int(onlineMemberCount ?? 0))
        }
        return status(text)
    }
    return PeerStatusWords(title: "", status: "")
}

public func peerViewMonoforumMainPeer(_ view: PeerView) -> Peer? {
    guard let channel = view.peers[view.peerId] as? TelegramChannel, channel.isMonoForum, let linkedId = channel.linkedMonoforumId else { return nil }
    return view.peers[linkedId]
}
