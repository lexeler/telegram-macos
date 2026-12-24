import LoomCore
import TelegramCore

enum ChatPeerPanelRecords {
    static func contact(canBlock: Bool, autoArchived: Bool, title: String?) -> LoomRecord {
        ["kind": "contact", "canBlock": .bool(canBlock), "autoArchived": .bool(autoArchived), "peerTitle": title.map { .string($0) } ?? .null]
    }

    static func report(autoArchived: Bool, invitedBot: PeerStatusSettings.Flags = []) -> LoomRecord {
        ["kind": "report", "autoArchived": .bool(autoArchived), "hasInvitedBotFlags": .bool(!invitedBot.isEmpty),
         "canReport": .bool(invitedBot.contains(.canReport)), "canBlock": .bool(invitedBot.contains(.canBlock))]
    }

    static func share(height: Double) -> LoomRecord { ["kind": "share", "panelHeight": .double(height)] }

    static func request(requester: String, chat: String, isChannel: Bool, date: Int32) -> LoomRecord {
        ["requester": .string(requester), "chat": .string(chat), "isChannel": .bool(isChannel), "timestamp": .int(Int(date))]
    }
}
