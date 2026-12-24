import Foundation
import TelegramCore

struct ChatHeaderFacts: Encodable {
    struct Channel: Encodable { var admin, creator: Bool }
    struct Topic: Encodable { var closed, owned: Bool }
    struct Call: Encodable { var participants: Int?; var joined, scheduled: Bool }
    struct Pin: Encodable { var dismissed, restricted: Bool }
    struct Status: Encodable {
        static let names: KeyValuePairs<PeerStatusSettings.Flags, String> = [.canReport: "report", .canBlock: "block", .canAddContact: "add", .canShareContact: "share", .autoArchived: "archived", .spam: "spam", .addExceptionWhenAddingContact: "exception", .suggestAddMembers: "members"]
        let flags: [String]
        let addable, inviter, requestTitle, requestDate: Bool

        init(_ settings: PeerStatusSettings, addable: Bool) {
            flags = Self.names.filter { settings.contains($0.key) }.map(\.value)
            self.addable = addable
            (inviter, requestTitle, requestDate) = (settings.botInviterId != nil, settings.requestChatTitle != nil, settings.requestChatDate != nil)
        }
    }
    var width: CGFloat; var sidebar = false; var mode: String; var layout: String?; var peerId, accountId: String
    var messages: Int?; var peer, mainPeer, bot: Bool; var premium: Bool?
    var blocked, restricted: Bool; var search = false, reporting = false, hidePin = false, photo = false, promo = false, translate = false; var fee: Bool
    var tags: Int?; var requests: Int32?; var requesters: Int?
    var channel: Channel?; var topic: Topic?; var call: Call?; var pin: Pin?; var status: Status?
}

extension PeerStatusSettings {
    func invitedBotActions(allowsBlock: Bool) -> Flags { flags.intersection(allowsBlock ? .suspiciousPeer : .canReport) }
}
