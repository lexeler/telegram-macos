import Postbox
import TelegramCore

public let clown: String = "🤡"

public extension StarGift {
    var generic: StarGift.Gift? {
        if case let .generic(gift) = self { return gift }
        return nil
    }

    var unique: StarGift.UniqueGift? {
        if case let .unique(unique) = self { return unique }
        return nil
    }
}

public extension String {
    static func stringForShortCallDurationSeconds(for seconds: Int32) -> String {
        seconds < 60 ? L.call.shortSeconds(Int(seconds)) : L.call.shortMinutes(Int(seconds) / 60)
    }
}

public func peerCompactDisplayTitles(_ peerIds: [PeerId], _ dict: SimpleDictionary<PeerId, Peer>) -> String {
    return peerIds.compactMap { dict[$0]?.compactDisplayTitle }.joined(separator: ", ")
}
