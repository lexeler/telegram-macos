import Postbox
import SwiftSignalKit
import TelegramCore

struct ChatPeerSafety {
    let block: (PeerId) -> Signal<Never, NoError>
    let report: (PeerId) -> Signal<Void, NoError>
    let reportInvitation: (PeerId) -> Signal<Bool, NoError>
    let removeChat: (_ id: PeerId, _ reportsSpam: Bool) -> Signal<Void, NoError>

    func block(_ person: PeerId, in chat: PeerId, reports: Bool, deletes: Bool) -> Signal<Never, NoError> {
        var requests = [block(person)]
        if deletes {
            requests.append(removeChat(chat, reports) |> ignoreValues)
        } else if reports {
            requests.append(report(person) |> ignoreValues)
        }
        return combineLatest(requests) |> ignoreValues
    }

    func reportSpam(_ chat: PeerId) -> Signal<Void, NoError> {
        report(chat) |> deliverOnMainQueue |> mapToSignal { _ in removeChat(chat, true) } |> deliverOnMainQueue
    }
}

extension ChatPeerSafety {
    init(_ engine: TelegramEngine, blocked: BlockedPeersContext) {
        self.init(block: { blocked.add(peerId: $0) |> `catch` { _ in .complete() } }, report: { engine.peers.reportPeer(peerId: $0) },
                  reportInvitation: { engine.peers.reportBotInvitationSpam(botPeerId: $0) }, removeChat: { engine.peers.removePeerChat(peerId: $0, reportChatSpam: $1) })
    }
}

extension PeerStatusSettings {
    func unarchived(keepsDetails: Bool = false) -> PeerStatusSettings {
        var result = keepsDetails ? self : PeerStatusSettings(flags: flags, managingBot: nil)
        result.flags.subtract([.autoArchived, .canBlock, .canReport])
        return result
    }
}

extension TelegramEngine {
    func returnFromArchive(_ id: PeerId, threadId: Int64?) -> Signal<Never, NoError> {
        let clearing: Signal<Void, NoError> = account.postbox.transaction { transaction in
            transaction.updatePeerCachedData(peerIds: [id]) { _, data in
                switch data {
                case let user as CachedUserData: return user.withUpdatedPeerStatusSettings((user.peerStatusSettings ?? PeerStatusSettings()).unarchived(keepsDetails: true))
                case let channel as CachedChannelData: return channel.withUpdatedPeerStatusSettings((channel.peerStatusSettings ?? PeerStatusSettings()).unarchived())
                case let group as CachedGroupData: return group.withUpdatedPeerStatusSettings((group.peerStatusSettings ?? PeerStatusSettings()).unarchived())
                default: return data
                }
            }
        }
        return combineLatest([peers.updatePeersGroupIdInteractively(peerIds: [id], groupId: .root), peers.updatePeerMuteSetting(peerId: id, threadId: threadId, muteInterval: nil) |> ignoreValues, clearing |> ignoreValues]) |> ignoreValues
    }
}
