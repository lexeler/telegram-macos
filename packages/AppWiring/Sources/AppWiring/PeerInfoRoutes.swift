import AppAnalytics
import ChatUI
import FeatureNavigation
import PeerInfoUI
import Postbox
import TelegramContext
import TelegramCore
public enum PeerInfoRoutes<Context: AppAccountContext> {
    public static var chat: ChatUIHooks.PeerInfoRoute {
        { source, context, peerId, threadInfo, stories, mediaMode, albumId, origin in
            guard let context = context as? Context else { return }
            PeerInfoSession<Context>.push(navigation: source?.navigationController ?? context.bindings.rootNavigation(), context: context, peerId: peerId, threadInfo: threadInfo, stories: stories, mediaMode: mediaMode, albumId: albumId, analyticsContext: origin)
        }
    }

    public static var reaction: (any AccountContextProtocol, PeerId, MessageId, AnalyticsContext) -> Void {
        { context, peerId, messageId, origin in
            guard let context = context as? Context else { return }
            PeerInfoSession<Context>.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId, source: .reaction(messageId), analyticsContext: origin)
        }
    }

    public static var edit: (any AccountContextProtocol, PeerId) -> Void {
        { context, peerId in
            guard let context = context as? Context else { return }
            PeerInfoSession<Context>.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId, initialState: .Edit)
        }
    }
}
