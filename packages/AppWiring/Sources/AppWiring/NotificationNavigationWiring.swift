import ChatCore
import ChatHistoryModel
import ChatListUI
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import LockdownDialogs
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public extension AccountContextProtocol {
    func pushReplyThread(_ result: ThreadInfo, fromId: MessageId) {
        let mode: ReplyThreadMode = result.isChannelPost ? .comments(origin: fromId) : .replies(origin: fromId)
        LoomScreens.open("chat.screen", context: self, native: ["location": ChatLocation.thread(result.message), "mode": ChatMode.thread(mode: mode), "focus": ChatFocusTarget(messageId: fromId) as Any, "holder": result.contextHolder as Any], presentation: .push)
    }
}

public enum NotificationNavigation {
    @discardableResult
    public static func perform(_ action: LaunchNavigation, in context: any AccountContextProtocol) -> Bool {
        let navigation = context.bindings.rootNavigation()
        let open = ((navigation.controller as? LoomScreenController)?.pageSession as? ChatInterfaceController)?.chatInteraction.chatLocation
        switch action {
        case let .chat(peerId, _):
            if open?.peerId == peerId {
                navigation.controller.scrollup()
            } else {
                confirmLockdownChat(context: context, peerId: peerId) {
                    LoomScreens.open("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], presentation: .push, navigation: navigation)
                }
            }
        case let .thread(threadId, fromId, threadData, _):
            if open?.peerId == threadId.peerId, open?.threadMsgId == threadId {
                navigation.controller.scrollup()
            } else if threadData != nil {
                _ = (ForumUI.openTopic(Int64(threadId.id), peerId: threadId.peerId, context: context) |> take(1)).start()
            } else if let fromId {
                _ = (pendingToast(fetchAndPreloadReplyThreadInfo(context: context, subject: .channelPost(threadId)) |> take(1), for: context.window)).start(next: { result in
                    confirmLockdownChatNavigation(context: context, peerId: ChatLocation.thread(result.message).peerId) { context.pushReplyThread(result, fromId: fromId) }
                })
            }
        case let .story(peerId):
            context.showStories(StoryInitialIndex(peerId: peerId, id: nil, messageId: nil))
        case .settings, .profile:
            return false
        }
        return true
    }
}
