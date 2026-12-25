import FeatureNavigation
import LockdownDialogs
import Postbox
import TelegramContext

public enum ChatWindows {
    public static var open: (any AccountContextProtocol, PeerId) -> Void = { _, _ in }
    public static var context: (any AccountContextProtocol, PeerId) -> (any AccountContextProtocol)? = { _, _ in nil }

    static func install() {
        AppActions.register(.chatListOpenPeerInNewWindow) { context, peerId in confirmLockdownChat(context: context, peerId: peerId) { open(context, peerId) } }
        AppActions.register(.featureExternalContext) { context, peerId in Self.context(context, peerId) }
    }
}
