import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore; import TelegramUtils

extension LoomAppDataAccountBackend {
    func startLoginWidget(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let target = hooks.loginWidget(call) else {
            emit(requestRead.operation == .loginWidgetEmoji ? .record([:]) : .null)
            return {}
        }
        if case let .loginWidgetEmoji(items) = requestRead.fields {
            let codes = Set((items ?? []).filter { !$0.isEmpty })
            guard !codes.isEmpty else {
                emit(.record([:]))
                return {}
            }
            let disposable = (target.animatedEmojies(codes) |> deliverOnMainQueue).start(next: { [hooks] stickers in
                let files = stickers.values.map { $0.file._parse() }
                hooks.presentStickers(files, call)
                emit(.record(stickers.mapValues { .string(hooks.stickerName($0.file._parse()) + ":inline") }))
            })
            return { disposable.dispose() }
        }
        guard let discovery = hooks.discovery else {
            emit(.null)
            return {}
        }
        hooks.present([target.bot], call)
        let originKey = call.origin.map(ObjectIdentifier.init)
        let originalAccount = String(engine.account.id.int64)
        let disposable = (hooks.activeAccounts |> take(1) |> deliverOnMainQueue).start(next: { [weak self, hooks] activeAccounts in
            guard let self else { return }
            if let originKey { self.loginWidgetAccounts[originKey] = activeAccounts }
            discovery.avatars(activeAccounts, call)
            let preferred = target.userIdHint.flatMap { hint in activeAccounts.first { ($0.1 as? TelegramUser)?.id == hint } }
            emit(.record([
                "preferred": .string(preferred.map { String($0.0.id.int64) } ?? originalAccount),
                "items": .list(activeAccounts.map { account, peer, _ in
                    .record([
                        "id": .string(String(account.id.int64)),
                        "name": .string(peer.displayTitle),
                        "phone": .string((peer as? TelegramUser)?.phone ?? ""),
                        "avatar": .string(hooks.avatarName(peer.id) + ":letters:14"),
                    ])
                }),
            ]))
        })
        return { [weak self] in
            disposable.dispose()
            if let originKey { self?.loginWidgetAccounts[originKey] = nil }
        }
    }

    func performLoginWidget(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let target = hooks.loginWidget(call) else { return }
        switch requestAction.fields {
        case .loginWidgetChooseAccount(let inputEvent, let inputSelected):
            let accounts = loginWidgetAccounts(for: call)
            guard !accounts.isEmpty else { return }
            target.chooseAccount(accounts, inputEvent, inputSelected, call)
        case .loginWidgetDecline(let inputAccountId):
            LoomLoginEngine(engine: TelegramEngine(account: loginWidgetAccount(inputAccountId, for: call)), subject: target.subject).declineLogin()
        default:
            break
        }
    }

    func writeLoginWidget(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard let target = hooks.loginWidget(call) else { return call.fail("failed") }
        let account: Account
        switch requestWrite.fields {
        case .loginWidgetRefresh(let key), .loginWidgetVerify(let key, _), .loginWidgetAccept(let key, _, _, _): account = loginWidgetAccount(key, for: call)
        default: return call.fail("invalid")
        }
        LoomLoginWidgetFlow.write(requestWrite, call, LoomLoginEngine(engine: TelegramEngine(account: account), subject: target.subject)) { [hooks] bot in
            hooks.present([bot], call)
            return (bot.displayTitle, hooks.avatarName(bot.id) + ":letters:24")
        }
    }

    private func loginWidgetAccounts(for call: LoomCall) -> [(Account, Peer, Bool)] {
        call.origin.flatMap { loginWidgetAccounts[ObjectIdentifier($0)] } ?? []
    }

    private func loginWidgetAccount(_ id: String, for call: LoomCall) -> Account {
        loginWidgetAccounts(for: call).first { String($0.0.id.int64) == id }?.0 ?? engine.account
    }
}
