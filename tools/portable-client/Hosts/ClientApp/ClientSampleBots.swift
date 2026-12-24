import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSampleBots: ClientBotActions {
    private struct Login: LoomLoginRequests {
        func requestLogin() -> Signal<MessageActionUrlAuthResult, NoError> {
            .single(.request(domain: "example.org", bot: ClientSample.guide, clientData: nil, flags: .requestWriteAccess, matchCodes: nil, userIdHint: nil)) |> delay(0.2, queue: .mainQueue())
        }

        func checkLogin(code: String) -> Signal<Bool, NoError>? { nil }

        func acceptLogin(write: Bool, phone: Bool, code: String?) -> Signal<MessageActionUrlAuthResult, MessageActionUrlAuthError> { .single(.accepted(url: "https://example.org/cabin?login=sample")) |> delay(0.2, queue: .mainQueue()) }

        func declineLogin() {}
    }

    private static let password = "sample"

    private let postbox: Postbox
    private let own: PeerId
    private var lastId: Int32 = 1000

    init(_ account: Account) { (postbox, own) = (account.postbox, account.peerId) }

    func call(_ message: MessageId, isGame: Bool, password: String?, data: MemoryBuffer?) -> Signal<MessageActionCallbackResult, MessageActionCallbackError> {
        let answer: Signal<MessageActionCallbackResult, MessageActionCallbackError>
        switch data.map({ String(decoding: $0.makeData(), as: UTF8.self) }) {
        case "alert": answer = .single(.alert("The trip can be cancelled until Friday."))
        case "password": answer = password == Self.password ? .single(.toast("The cabin is booked in Mira's name")) : .fail(.invalidPassword)
        default: answer = .single(.toast("You are checked in"))
        }
        return .complete() |> delay(0.2, queue: .mainQueue()) |> then(answer)
    }

    func share(_ peers: [PeerId], with message: MessageId, button: Int32) -> Signal<Void, SendBotRequestedPeerError> {
        lastId += 1
        let id = MessageId(peerId: message.peerId, namespace: Namespaces.Message.Cloud, id: lastId), own = own
        return postbox.transaction { transaction in
            let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: Int32(Date().timeIntervalSince1970), flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                                                          authorId: own, text: "", attributes: [], media: [TelegramMediaAction(action: .requestedPeer(buttonId: button, peerIds: peers))])], location: .Random)
        } |> castError(SendBotRequestedPeerError.self)
    }

    func login(_ message: MessageId, button: Int32) -> any LoomLoginRequests { Login() }
}
