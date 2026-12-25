import AppAnalytics
import AvatarEditorUI
import CaptureExclusion
import ChatCore
import ChatInputPanel
import ChatListUI
import ChatMessageContent
import ChatUI
import FeatureNavigation
import Foundation
import InputDataUI
import LoomUI
import PeerInfoUI
import PeerMediaUI
import PeerModerationUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

extension PeerMediaPhotosPage: @retroactive PeerInfoMediaPhotosSearchable {}

/// The profile's hooks that both apps share. `extend` is called before the hooks are installed: the Mac sets what only it has there
/// (music player window, gift surfaces with Metal, the bot widget row, calls); what nobody sets stays at the defaults of `PeerInfoUIHooks`.
public func installPeerInfo<Context: AppAccountContext>(
    _: Context.Type,
    showProfileMusicPlayerList: @escaping (any AccountContextProtocol, EnginePeer, TelegramMediaFile, ProfileSavedMusicContext.State?, ProfileSavedMusicContext) -> Void = PeerInfoUIHooks.placeholder.showProfileMusicPlayerList,
    activeProfileMusic: @escaping (any AccountContextProtocol, PeerId) -> (state: ProfileSavedMusicContext.State?, context: ProfileSavedMusicContext, playing: TelegramMediaFile?)? = PeerInfoUIHooks.placeholder.activeProfileMusic,
    extend: (inout PeerInfoUIHooks) -> Void = { _ in }
) {
    var hooks = PeerInfoUIHooks(showProfileMusicPlayerList: showProfileMusicPlayerList, activeProfileMusic: activeProfileMusic)
    configurePeerInfoUIHooks(&hooks)
    configurePeerInfoChatHooks(&hooks, Context.self)
    extend(&hooks)
    PeerInfoUIHooks.install(hooks)
    registerPeerInfoAppActions()
}

/// What the profile asks of the account that does not depend on the kind of chat screen: the member list, the media of a profile, the shared photos,
/// forums, the reasons of a report, the avatar of a video, text selection, the capture exclusion of a window and the dice.
public func configurePeerInfoUIHooks(_ hooks: inout PeerInfoUIHooks) {
    hooks.members = { context, source in
        guard let context = context as? any AppAccountContext else { return nil }
        let manager = context.peerChannelMemberCategoriesContextsManager
        let peerId = source.peerId
        return context.loomAppData.memberList(peerId: peerId, rows: source.rows,
            loadMore: { [weak source] in source?.loadMore() },
            refresh: { [weak source] in source?.refresh($0, run: $1) },
            remove: { [weak source] in source?.remove($0, peer: $1, request: $2, failed: $3) },
            ban: { manager.updateMemberBannedRights(peerId: peerId, memberId: $0, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max)) })
    }
    hooks.makeMediaPhotosPage = { PeerMediaPhotosPage() }
    hooks.openForum = { ForumUI.open($0, addition: $1, context: $2) }
    hooks.selectReportReason = reportReasonSelector(context:)
    hooks.selectVideoAvatar = { context, path, localize, signal, confirm in
        selectVideoAvatar(context: context, path: path, localize: localize, signal: { signal($0 |> map(peerInfoVideoAvatarState)) }, confirm: confirm)
    }
    hooks.showAvatarConstructor = { context, photo, video in
        presentAvatarConstructor(context: context) { makeAvatarVideo($0, updatePhoto: photo, updateVideo: { video($0 |> map(peerInfoVideoAvatarState)) }) }
    }
    hooks.profileMedia = { context, peer, bot, archive in
        (context as? any AppAccountContext)?.loomAppData.profileMediaSources(peer: peer, bot: bot, archive: archive)
    }
    hooks.selectionRestriction = MessageActionsRestriction.text
    hooks.addCaptureExclusion = { accountCaptureExclusionManager(for: $0)?.addExclusion(for: $1, view: $2) }
    hooks.removeCaptureExclusion = { if let token = $1 as? CaptureExclusionManager.Token { accountCaptureExclusionManager(for: $0)?.removeExclusion(token, for: $2) } }
    hooks.diceAnimationEffect = { ($0 as? any DiceCacheContextProviding)?.diceCache.animationEffect(for: $1) ?? .single([]) }
}

/// What the profile asks of the open chat: is this the chat of that person, translate it, search in it, show the music player in it.
/// They need the concrete account type, because `ChatController.binding` is made for it.
public func configurePeerInfoChatHooks<Context: AccountContextProtocol>(_ hooks: inout PeerInfoUIHooks, _: Context.Type) {
    hooks.isChatControllerForPeer = { controller, peerId, requireNoThread in
        guard let chat = ChatController<Context>.binding(controller) else { return false }
        return requireNoThread ? (chat.chatLocation.peerId == peerId && chat.chatLocation.threadId == nil) : chat.chatInteraction.peerId == peerId
    }
    hooks.triggerChatTranslation = { controller in
        guard let chat = ChatController<Context>.binding(controller), let to = chat.chatInteraction.presentation.translateState?.to else { return }
        chat.chatInteraction.translateTo(to)
    }
    hooks.openChatSearch = { ChatController<Context>.binding($0)?.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: true)) } }
    hooks.showInlineAudioPlayerInChat = { navigation, controller in
        guard let chat = ChatController<Context>.binding(navigation.stack.first { ChatController<Context>.binding($0) != nil }) else { return false }
        chat.showInlineAudioPlayer(controller)
        return true
    }
}

/// The profile of a channel asks for the manager of its invite links through an app action.
public func registerPeerInfoAppActions() {
    AppActions.register(.peerInfoMakeInviteLinksManager) { context, peerId in
        guard let store = (context as? any AppAccountContext)?.loomAppData.inviteLinkStore(peerId, adminId: nil) else { return nil }
        return (store, store.state |> map { LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") == 1 ? $0.totalCount : $0.effectiveCount })
    }
}

private func peerInfoVideoAvatarState(_ state: VideoAvatarGeneratorState) -> PeerInfoVideoAvatarState {
    switch state {
    case let .start(thumb): return .start(thumb: thumb)
    case let .progress(progress): return .progress(progress)
    case let .complete(thumb, video, keyFrame): return .complete(thumb: thumb, video: video, keyFrame: keyFrame)
    case .error: return .error
    }
}
