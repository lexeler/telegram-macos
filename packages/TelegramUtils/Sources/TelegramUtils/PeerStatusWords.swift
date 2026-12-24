import Postbox
import TelegramCore

public func peerViewMonoforumMainPeer(_ view: PeerView) -> Peer? {
    guard let channel = view.peers[view.peerId] as? TelegramChannel, channel.isMonoForum, let linkedId = channel.linkedMonoforumId else { return nil }
    return view.peers[linkedId]
}
