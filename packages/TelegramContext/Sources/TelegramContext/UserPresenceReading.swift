import Foundation
import LoomCore
import TelegramCore

/// What a person's presence means at one moment: the single answer every list, header and picture asks for.
/// It is decided by `relativeUserPresenceStatus` (clock difference to the server removed, 30 seconds of grace after
/// the last activity, the expiry second still counts as online) and carries the "hidden" mark of the server along.
public struct UserPresenceReading: Equatable {
    public enum Kind: String {
        case online, lastSeen, recently, lastWeek, lastMonth, longAgo
    }

    public let kind: Kind
    /// Online: the second until which the person counts as online. Last seen: the second of the last activity.
    /// Both on the clock of this device. 0 for every other kind.
    public let at: Int32
    /// The person hides the exact time (the server only says "recently", "within a week" or "within a month").
    public let isHidden: Bool

    public init(kind: Kind, at: Int32 = 0, isHidden: Bool = false) {
        (self.kind, self.at, self.isHidden) = (kind, at, isHidden)
    }

    public var isOnline: Bool { kind == .online }
}

public func readUserPresence(_ presence: TelegramUserPresence, timeDifference: TimeInterval, relativeTo timestamp: Int32) -> UserPresenceReading {
    let hidden = UserPresenceFacts.isHidden(presence)
    switch relativeUserPresenceStatus(presence, timeDifference: timeDifference, relativeTo: timestamp) {
    case .offline: return UserPresenceReading(kind: .longAgo)
    case let .online(until): return UserPresenceReading(kind: .online, at: until, isHidden: hidden)
    case let .lastSeen(seen): return UserPresenceReading(kind: .lastSeen, at: seen)
    case .recently: return UserPresenceReading(kind: .recently, isHidden: hidden)
    case .lastWeek: return UserPresenceReading(kind: .lastWeek, isHidden: hidden)
    case .lastMonth: return UserPresenceReading(kind: .lastMonth, isHidden: hidden)
    }
}

public func readUserPresence(_ presence: EnginePeer.Presence, timeDifference: TimeInterval, relativeTo timestamp: Int32) -> UserPresenceReading {
    readUserPresence(presence._asPresence(), timeDifference: timeDifference, relativeTo: timestamp)
}

/// The facts of a presence as documents read them: the rule itself (online or not, "last seen ...") runs in the
/// document, because it has to go on ticking while no new data arrives (`dates.userOnline`, `dates.userPresence`).
/// `status` is one of `none`, `present`, `recently`, `lastWeek`, `lastMonth`; `timestamp` is the server second of the
/// last activity (`present` only), `lastActivity` the server second of the last activity (`recently` only), `hidden`
/// is set when the person hides the exact time. No presence at all (unknown) is `null`, which documents show as
/// "last seen recently", as the chat header does.
public enum UserPresenceFacts {
    /// `none`, `present`, `recently`, `lastWeek` or `lastMonth`: the one set of words documents read.
    public static func word(_ presence: TelegramUserPresence) -> String {
        switch presence.status {
        case .none: return "none"
        case .present: return "present"
        case .recently: return "recently"
        case .lastWeek: return "lastWeek"
        case .lastMonth: return "lastMonth"
        }
    }

    /// The person hides the exact time: the server only says "recently", "within a week" or "within a month".
    public static func isHidden(_ presence: TelegramUserPresence) -> Bool {
        switch presence.status {
        case let .recently(hidden), let .lastWeek(hidden), let .lastMonth(hidden): return hidden
        case .none, .present: return false
        }
    }

    public static func record(_ presence: TelegramUserPresence?) -> Value {
        guard let presence else { return .null }
        let status = Value.string(word(presence))
        switch presence.status {
        case .none: return .record(["status": status])
        case let .present(until): return .record(["status": status, "timestamp": .int(Int(until))])
        case .recently: return .record(["status": status, "lastActivity": .int(Int(presence.lastActivity)), "hidden": .bool(isHidden(presence))])
        case .lastWeek, .lastMonth: return .record(["status": status, "hidden": .bool(isHidden(presence))])
        }
    }
}
