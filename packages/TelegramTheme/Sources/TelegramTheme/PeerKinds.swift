import Postbox
import TelegramCore

extension Peer {
    public var isGroup:Bool {
        return self is TelegramGroup
    }

    public var botInfo: BotUserInfo? {
        return (self as? TelegramUser)?.botInfo
    }

    public var isSupergroup: Bool {
        guard let channel = self as? TelegramChannel, case .group = channel.info else { return false }
        return true
    }

    public var isBot: Bool {
        return botInfo != nil
    }

    public var isChannel: Bool {
        guard let channel = self as? TelegramChannel, case .broadcast = channel.info else { return false }
        return true
    }
}
