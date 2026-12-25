import InputDataUI
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

/// What the pages (invite links, boosts, suggested posts, the pages of stars) ask of the app when a person presses a link, a name, a message, "Share" or "Block".
extension StartContext {
    func pageHooks(visibility: Signal<LoomTelegramReadVisibility, NoError>) -> LoomAppDataAccountHooks {
        LoomAppDataAccountHooks(
            context: self,
            present: { [engine] peers, call in LoomPeerAvatars.source(call, account: engine.account)?.update(peers) },
            visibility: visibility,
            openPeer: { [weak self] peerId, _ in self?.openChat(.peer(peerId)) },
            openMessage: { [weak self] messageId, _ in self?.openChat(.peer(messageId.peerId), focus: ChatFocusTarget(messageId: messageId)) },
            openURL: { url, _ in StartChatLink.web(url).open() },
            share: { [weak self] url, _ in self?.copyLink(url) },
            block: { [weak self] peerId, block, _ in self?.setBlocked(peerId, block: block) }
        )
    }

    /// Until the share window is linked here, "Share" puts the link on the clipboard and says so.
    func copyLink(_ url: String) {
        Platform.current.pasteboard.copy(url)
        LoomAppUI.toast(L.share.linkCopied, for: window)
    }

    func setBlocked(_ peerId: PeerId, block: Bool) {
        let context = self
        _ = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { peer in
            guard let peer else { return }
            var target = peer.id
            if case let .secretChat(chat) = peer { target = chat.regularPeerId }
            guard block else {
                _ = context.blockedPeersContext.remove(peerId: target).start()
                return
            }
            LoomAppUI.ask(L.peerInfo.blockText(peer._asPeer().displayTitle), title: L.peerInfo.blockHeader, ok: L.peerInfo.blockOK, for: context.window) { answer in
                guard answer.ok else { return }
                _ = pendingToast(context.blockedPeersContext.add(peerId: target) |> deliverOnMainQueue, for: context.window).start(error: { _ in
                    LoomAppUI.info(L.unscoped.unknownError, for: context.window)
                })
            }
        })
    }
}
