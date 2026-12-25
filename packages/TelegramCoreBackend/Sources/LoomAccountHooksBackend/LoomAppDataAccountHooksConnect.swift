import Foundation
import FoundationUtils
import InputDataUI
import Localization
import LoomCore; import LoomUI
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore; import TelegramTheme; import TelegramUtils
import TelegramEngineBackend

extension LoomAppDataAccountHooks {
    public mutating func connect(to context: any AccountContextProtocol & LoomBackendContext,
                                 present: (([Peer], LoomCall) -> Void)? = nil, openPeer: ((PeerId, LoomCall) -> Void)? = nil,
                                 openMessage: ((MessageId, LoomCall) -> Void)? = nil, openURL: ((String, LoomCall) -> Void)? = nil,
                                 share: ((String, LoomCall) -> Void)? = nil, block: ((PeerId, Bool, LoomCall) -> Void)? = nil) {
        if let present { self.present = present }
        if let openPeer { self.openPeer = openPeer }
        if let openMessage { self.openMessage = openMessage }
        if let openURL { self.openURL = openURL }
        if let share { self.share = share }
        if let block { self.block = block }
        (self.context, accountManager) = (context, context.sharedContext.accountManager)
        languageCode = appearanceSignal |> map { Optional($0.language.baseLanguageCode) }
        activeAccounts = context.sharedContext.activeAccountsWithInfo |> map { primary, accounts in accounts.map { ($0.account, $0.peer, $0.account.id == primary) } }
        chatLocation = context.globalPeerHandler.get() |> map { ($0?.peerId, $0?.threadId) }
        (avatarName, stickerName) = (LoomPeerAvatars.name, LoomStickerFiles.name)
        savedAvatarName = { LoomPeerAvatars.savedLookName($0, accountPeerId: $0) }
        isCopyProtected = { $0.isCopyProtected(cachedData: $1) }
        presentStickers = { files, call in if let stickers = call.ownerScreen?.stickerFiles { files.forEach { stickers.register($0) } } }
        stickerFile = { $1.ownerScreen?.stickerFiles.file($0) }
        listDate = { DateUtils.string(forMessageListDate: $0) ?? "" }
        localizationRevision = { ObjectIdentifier(appCurrentLanguage).hashValue }
        forumTopics = { chatListViewForLocation(chatListLocation: .forum(peerId: $1), location: .Initial(100, nil), filter: nil, account: $0) |> map { $0.list } }
        hostObject = { $1.ownerScreen?.hostObject($0) ?? $1.ownerScreen?.host() }
        joinRequests = { $0.host() }
        workspace = { ($0.ownerScreen?.hostObject("developer.workspace") as AnyObject?) as? any LoomWorkspaceEditing }
        secretText = { ($1.origin as? LoomView)?.secretField($0).text ?? "" }
        pendingUpgrade = { [weak context] signal in context.map { pendingToast(signal, for: $0.hostWindow) } ?? signal }
        pending = { [weak context] signal, call in (call.hostWindow ?? context?.hostWindow).map { pendingToast(signal, for: $0, shouldPresent: { !call.isCancelled }) } ?? signal }
        moreChannelMembers = { [weak context] id, call in if let context, let h = (call.ownerScreen?.hostObject("peers.channelMembers.ctrl") as Atomic<PeerChannelMemberCategoryControl?>?)?.with({ $0 }) { context.peerChannelMemberCategoriesContextsManager.loadMore(peerId: id, control: h) } }
        updateMemberRank = { [weak context] id, member, rank, call in (call.ownerScreen?.hostObject("peers.memberRankParticipant") as Atomic<RenderedChannelParticipant>?).flatMap { p in context?.peerChannelMemberCategoriesContextsManager.updateChatRank(peerId: id, memberId: member, rank: rank, participant: p.with { $0 }) } }
        onlineCounts = { [weak context] id, recentOnly in
            guard let manager = context?.peerChannelMemberCategoriesContextsManager else { return .single(nil) }
            return recentOnly ? manager.recentOnline(peerId: id) |> map { (total: nil, recent: $0) } : manager.recentOnlineSmallCounts(peerId: id) |> map { (total: $0.total, recent: $0.recent) }
        }
        openPrivacyLimited = { [weak context] id, ids, forbidden in if let context { LoomScreens.open("invite.privacyLimited", context: context, state: ["peerId": .int(Int(id.toInt64())), "ids": .list(ids.map { .int(Int($0.toInt64())) })], native: ["forbidden": forbidden], presentation: .modal) } }
        requestPassword = { [weak context] title, desc, call, check in
            guard let context else { return }
            LoomScreens.present("input.password", context: context, state: ["promptTitle": .record(["text": .string(title)]), "description": .string(desc)], native: ["check": { check($0) |> mapError { switch $0 { case .wrong: "wrong" case .generic: "" case let .custom(m): m } } } as (String) -> Signal<Never, String>], window: call.hostWindow ?? context.hostWindow)
        }
        passwordFlow = { call in
            guard let screen = call.ownerScreen, ["settings.twostep", "settings.twostep.entry", "settings.twostep.reset"].contains(screen.screenId) else { return nil }
            let passwords = screen.hostObject("twoStep.credentials") { LoomPasswordFlow.Credentials() }
            return screen.hostObject("twoStep.flow") { LoomPasswordFlow(passwords) }
        }
    }
}
