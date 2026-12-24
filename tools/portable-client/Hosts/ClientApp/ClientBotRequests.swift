import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

protocol ClientBotActions {
    func call(_ message: MessageId, isGame: Bool, password: String?, data: MemoryBuffer?) -> Signal<MessageActionCallbackResult, MessageActionCallbackError>
    func share(_ peers: [PeerId], with message: MessageId, button: Int32) -> Signal<Void, SendBotRequestedPeerError>
    func login(_ message: MessageId, button: Int32) -> any LoomLoginRequests
}

struct ClientEngineBots: ClientBotActions {
    let engine: TelegramEngine

    func call(_ message: MessageId, isGame: Bool, password: String?, data: MemoryBuffer?) -> Signal<MessageActionCallbackResult, MessageActionCallbackError> {
        engine.messages.requestMessageActionCallback(messageId: message, isGame: isGame, password: password, data: data)
    }

    func share(_ peers: [PeerId], with message: MessageId, button: Int32) -> Signal<Void, SendBotRequestedPeerError> {
        engine.peers.sendBotRequestedPeer(messageId: message, buttonId: button, requestedPeerIds: peers)
    }

    func login(_ message: MessageId, button: Int32) -> any LoomLoginRequests { LoomLoginEngine(engine: engine, subject: .message(id: message, buttonId: button)) }
}

final class ClientBotRequests {
    var actions: any ClientBotActions
    weak var main: ClientMain?
    private let answering = MetaDisposable()

    init(_ actions: any ClientBotActions) { self.actions = actions }

    deinit { answering.dispose() }

    func cancel() { answering.set(nil) }

    func call(_ message: MessageId, isGame: Bool = false, data: MemoryBuffer? = nil, needsPassword: Bool = false) {
        answering.set((actions.call(message, isGame: isGame, password: nil, data: data) |> deliverOnMainQueue).start(next: { [weak self] in self?.show($0) }, error: { [weak self] error in
            guard let main = self?.main else { return }
            switch error {
            case .invalidPassword where needsPassword: self?.askPassword(message, data)
            case .twoStepAuthMissing where needsPassword: main.pages.refuseTransfer(offersTwoStep: true)
            case .twoStepAuthTooFresh where needsPassword, .authSessionTooFresh where needsPassword: main.pages.refuseTransfer(offersTwoStep: false)
            default: main.app.toast(main.labels.text("BotsActions.AnswerTimedOut"))
            }
        }))
    }

    private func show(_ result: MessageActionCallbackResult) {
        guard let main else { return }
        switch result {
        case .none: break
        case let .alert(text): main.app.ask(ClientDialog(text: text, single: true)) { _ in }
        case let .toast(text): main.app.toast(text)
        case let .url(link): if let history = main.history { main.history(history, visit: ClientLink.masked + link) }
        }
    }

    private func askPassword(_ message: MessageId, _ data: MemoryBuffer?) {
        let actions = actions
        main?.pages.askPassword("Bot.TransferOwnership.Password.Title", "Bot.TransferOwnership.Password.Desc") { [weak self] password in
            actions.call(message, isGame: false, password: password, data: data) |> deliverOnMainQueue |> beforeNext { self?.show($0) } |> ignoreValues |> mapError {
                if case .invalidPassword = $0 { return "wrong" }
                return "generic"
            }
        }
    }

    func choose(_ type: ReplyMarkupButtonRequestPeerType, limit: Int32, for message: MessageId, button: Int32) {
        guard let main else { return }
        if case .createBot = type { return main.pages.unavailable() }
        let request = BotPeerRequest(type: type, limit: limit), labels = main.labels
        let confirm: ClientPicker.Request.Confirmation? = request.addsBot ? { [weak main] peers, done in main?.pages.confirm(request, peers, done) } : nil
        main.pages.pick(ClientPicker.Request(title: labels.text(request.title), kinds: [], isMultiple: limit > 1, offersOwn: true, limit: Int(limit), limitText: labels.text("SelectPeers.LimitReached", String(limit)), bot: request, confirm: confirm)) { [weak self] ids, _ in
            let peers = ids.compactMap(Int64.init).map { PeerId($0) }
            guard let self, !peers.isEmpty else { return }
            let _ = (self.actions.share(peers, with: message, button: button) |> deliverOnMainQueue).start(error: { [weak self] _ in self?.main?.app.toast(labels.text("UnknownError")) })
        }
    }

    func logIn(_ link: String, for message: MessageId, button: Int32) {
        let login = actions.login(message, button: button)
        answering.set((login.requestLogin() |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let main = self?.main, let history = main.history else { return }
            switch result {
            case let .request(domain, bot, client, flags, codes, _): main.pages.logIn(ClientSiteLogin(login, on: main.pages), domain: domain, bot: bot, client: client, flags: flags, codes: codes)
            case let .accepted(address): if let address { main.app.visit(address) }
            case .default: main.history(history, visit: ClientLink.masked + link)
            }
        }))
    }
}

extension BotPeerRequest {
    var botRights: TelegramChatAdminRightsFlags? {
        switch type {
        case let .group(group): return group.botAdminRights?.rights
        case let .channel(channel): return channel.botAdminRights?.rights
        case .user, .createBot: return nil
        }
    }

    var addsBot: Bool {
        if case let .group(group) = type, group.botParticipant { return true }
        return botRights != nil
    }
}

extension ClientPages {
    func confirm(_ request: BotPeerRequest, _ peers: [Peer], _ done: @escaping (Bool) -> Void) {
        let chats = peers.map(labels.title).joined(separator: ", ")
        guard let rights = request.botRights else { return ask(ClientDialog(text: labels.text("Confirm.AddBotToGroup", chats))) { done($0 == "ok") } }
        let isGroup = peers.first.map(labels.isGroup) ?? true, names = BotPeerRequest.rights.filter { rights.contains($0.flag) }.map { labels.right($0.id, isGroup: isGroup) }
        let question = labels.text(isGroup ? "Bot.AddToChat.Add.AdminAlertTextGroup" : "Bot.AddToChat.Add.AdminAlertTextChannel", chats).replacingOccurrences(of: "**", with: "")
        let text = names.isEmpty ? question : question + "\n\n" + names.joined(separator: ", ")
        ask(ClientDialog(title: labels.text("Channel.AddBot.Confirm.Title.Admin"), text: text, ok: labels.text("Channel.AddBot.Confirm.Ok.Admin"))) { done($0 == "ok") }
    }

    func askPassword(_ title: String, _ description: String, _ check: @escaping (String) -> Signal<Never, String>) {
        let checking = MetaDisposable()
        let made = make("input.password", ["description": .string(labels.text(description))]) { libraries in
            libraries.implementAsync("ui.checkSecret") { arguments, call in
                let password = (call.origin as? Screen)?.text(arguments.first?.asString ?? "") ?? ""
                checking.set(check(password).start(error: { call.fail(["kind": .string($0)]) }, completed: { call.reply() }))
            }
        }
        guard let made else { return }
        show(made, title: labels.text(title), button: "Navigation.Done", focus: ["password"], size: CGSize(width: 300, height: 300), isAbove: true, cancelled: { checking.dispose() }) { _ in checking.dispose() }
    }

    func refuseTransfer(offersTwoStep: Bool) {
        let dialog = ClientDialog(title: labels.text("Bot.TransferOwner.Error.Title"), text: labels.text("Bot.TransferOwner.Error.Text"), cancel: labels.text("Modal.Cancel"), third: offersTwoStep ? labels.text("Bot.TransferOwner.Error.Enable2FA") : "")
        ask(dialog) { [weak self] in if $0 == "third" { self?.account.openTwoStep() } }
    }
}
