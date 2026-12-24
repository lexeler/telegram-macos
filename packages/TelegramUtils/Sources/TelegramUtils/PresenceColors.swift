import Foundation
import PlatformServices
import TelegramCore
import TelegramTheme

public func userPresenceText(_ presence: TelegramUserPresence, timeDifference: TimeInterval, relativeTo timestamp: Int32, expanded: Bool = false, customTheme: UserPresenceColors? = nil) -> (String, Bool, PlatformColor) {
    let (text, active) = userPresenceWords(presence, timeDifference: timeDifference, relativeTo: timestamp, expanded: expanded)
    return (text, active, active ? customTheme?.accentColor ?? theme.colors.accent : customTheme?.grayTextColor ?? theme.colors.grayText)
}

public struct UserPresenceColors {
    public let grayTextColor: PlatformColor
    public let accentColor: PlatformColor
    public init(grayTextColor: PlatformColor, accentColor: PlatformColor) {
        self.grayTextColor = grayTextColor
        self.accentColor = accentColor
    }
}
