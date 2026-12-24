import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSiteLogin: LoomAppDataBackend {
    let hub = LoomAppDataHub()
    private let requests: any LoomLoginRequests
    private let account: Account
    private let labels: ClientLabels
    private let avatars: ClientAvatars

    init(_ requests: any LoomLoginRequests, on pages: ClientPages) { (self.requests, account, labels, avatars) = (requests, pages.account.account, pages.labels, pages.avatars) }

    func bot(_ peer: Peer) -> LoomLoginWidgetFlow.Bot { (labels.person(peer), avatars.name(peer) + ":letters:24") }

    private var accounts: Signal<Value, NoError> {
        account.postbox.loadedPeerWithId(account.peerId) |> take(1) |> deliverOnMainQueue |> map { [account, labels, avatars] peer in
            let id = Value.string(String(account.id.int64))
            return ["preferred": id, "items": [["id": id, "name": .string(labels.person(peer)), "phone": .string((peer as? TelegramUser)?.phone ?? ""), "avatar": .string(avatars.name(peer) + ":letters:14")]]]
        }
    }

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        switch request.fields {
        case .loginWidgetAccounts:
            let disposable = accounts.start(next: { emit(LoomAppDataUpdate($0)) })
            return { disposable.dispose() }
        case .loginWidgetEmoji: emit(LoomAppDataUpdate([:]))
        default: break
        }
        return {}
    }

    func setting(_ key: String) -> LoomAppSetting? { nil }

    func present(_ native: Any, for call: LoomCall) {}

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        if case .loginWidgetDecline = request.fields { requests.declineLogin() }
    }

    func write(_ request: LoomWriteRequest, _ call: LoomCall) { LoomLoginWidgetFlow.write(request, call, requests, bot) }
}

extension ClientPages {
    func logIn(_ login: ClientSiteLogin, domain: String, bot: Peer, client: MessageActionUrlAuthResult.ClientData?, flags: MessageActionUrlAuthResult.Flags, codes: [String]?) {
        let prompt = LoomLoginWidgetFlow.prompt(domain: domain, bot: login.bot(bot), client: client, flags: flags, codes: codes)
        guard let made = make("auth.loginwidget", ["prompt": prompt, "accountId": .string(String(account.account.id.int64)), "urlAuth": false, "reportsResult": false], backend: login) else { return }
        show(made, title: nil, size: CGSize(width: 340, height: 0), isAbove: true)
    }
}
