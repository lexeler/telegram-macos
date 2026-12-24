import Foundation
import ColorPalette
import Strings
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import PlatformServices

public struct PeerStatusStringTheme {
    public let titleColor: PlatformColor
    public let statusColor: PlatformColor
    public let highlightColor: PlatformColor
    public let highlightIfActivity: Bool

    public init(titleColor: PlatformColor = theme.colors.text, statusColor: PlatformColor = theme.colors.grayText, highlightColor: PlatformColor = theme.colors.accent, highlightIfActivity: Bool = true) {
        self.titleColor = titleColor
        self.statusColor = statusColor
        self.highlightColor = highlightColor
        self.highlightIfActivity = highlightIfActivity
    }

    public init(_ colors: ColorPalette, highlightIfActivity: Bool = true) {
        self.init(titleColor: colors.text, statusColor: colors.grayText, highlightColor: colors.accent, highlightIfActivity: highlightIfActivity)
    }
}

public struct PeerStatusStringResult: ValueEquatable {
    public let title: String
    public let status: String
    public let titleColor: PlatformColor
    public let statusColor: PlatformColor
    public let presence: TelegramUserPresence?

    public init(title: String, status: String, theme: PeerStatusStringTheme, statusColor: PlatformColor? = nil, presence: TelegramUserPresence? = nil) {
        self.title = title
        self.status = status
        self.titleColor = theme.titleColor
        self.statusColor = statusColor ?? theme.statusColor
        self.presence = presence
    }

    private init(_ source: PeerStatusStringResult, title: String, status: String) {
        self.title = title
        self.status = status
        self.titleColor = source.titleColor
        self.statusColor = source.statusColor
        self.presence = source.presence
    }

    public func withUpdatedTitle(_ string: String) -> PeerStatusStringResult {
        PeerStatusStringResult(self, title: string, status: status)
    }

    public func withUpdatedStatus(_ string: String) -> PeerStatusStringResult {
        PeerStatusStringResult(self, title: title, status: string)
    }

    public func isValueEqual(to rhs: PeerStatusStringResult) -> Bool {
        title == rhs.title && status == rhs.status && titleColor == rhs.titleColor
            && statusColor == rhs.statusColor && arePeerPresencesEqual(presence, rhs.presence)
    }
}

public func stringStatus(for peerView: PeerView, context: any AccountContextProtocol, theme: PeerStatusStringTheme = PeerStatusStringTheme(), onlineMemberCount: Int32? = nil, memberCount preciseMemberCount: Int32? = nil, expanded: Bool = false, ignoreActivity: Bool = false) -> PeerStatusStringResult {
    stringStatus(for: peerView, timeDifference: { context.timeDifference }, theme: theme, onlineMemberCount: onlineMemberCount, memberCount: preciseMemberCount, expanded: expanded, ignoreActivity: ignoreActivity)
}

func stringStatus(for peerView: PeerView, timeDifference: () -> TimeInterval, theme: PeerStatusStringTheme, onlineMemberCount: Int32? = nil, memberCount preciseMemberCount: Int32? = nil, expanded: Bool = false, ignoreActivity: Bool = false) -> PeerStatusStringResult {
    let words = peerStatusWords(for: peerView, timeDifference: timeDifference, onlineMemberCount: onlineMemberCount, memberCount: preciseMemberCount, expanded: expanded, ignoreActivity: ignoreActivity)
    return PeerStatusStringResult(title: words.title, status: words.status, theme: theme, statusColor: words.active && theme.highlightIfActivity ? theme.highlightColor : nil, presence: words.presence)
}
