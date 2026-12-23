import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

enum ClientSendFailures {
    static func facts(_ code: String?, _ peer: Peer?, _ labels: ClientLabels) -> [String: Value] {
        var facts: [String: Value] = ["channel": .bool(labels.kind(peer) == "channel"), "peer": .string(labels.short(peer))]
        if let code {
            facts["code"] = .string(code)
            facts["reason"] = sendMessageReasonForError(code).map { .string("\($0)") }
        }
        return facts
    }

    static func question(_ spec: [String: Value], cancel: String) -> ClientDialog {
        func text(_ name: String) -> String { spec[name]?.asString ?? "" }
        return ClientDialog(title: text("title"), text: text("text"), ok: text("ok"), cancel: cancel, third: text("third"))
    }

    static func reason(_ transaction: Transaction, _ id: MessageId) -> (code: String?, peer: Peer?, isPaid: Bool)? {
        guard let message = transaction.getMessage(id), message.flags.contains(.Failed) else { return nil }
        let code = message.attributes.lazy.compactMap { ($0 as? OutgoingMessageInfoAttribute)?.sendErrorCode }.first
        let peer = transaction.getPeer(id.peerId), cached = transaction.getPeerCachedData(peerId: id.peerId) as? CachedUserData
        let price = (peer as? TelegramChannel).map { $0.flags.contains(.isCreator) || $0.adminRights != nil ? nil : $0.sendPaidMessageStars } ?? cached?.sendPaidMessageStars
        return (code, peer, (price?.value ?? 0) > 0)
    }

    static func group(_ transaction: Transaction, _ id: MessageId) -> [MessageId] {
        guard let message = transaction.getMessage(id), message.flags.contains(.Failed) else { return [] }
        let messages = message.groupingKey == nil ? [message] : transaction.getMessageGroup(id) ?? [message]
        return messages.filter { $0.flags.contains(.Failed) }.map(\.id)
    }
}

extension ClientMain {
    func history(_ history: ClientHistory, resend id: MessageId) {
        let postbox = account.postbox
        let _ = (postbox.transaction { ClientSendFailures.reason($0, id) } |> deliverOnMainQueue).start(next: { [weak self, weak history] failure in
            guard let self, let failure, let history, self.history === history,
                  let spec = self.menus.value("chat.send-failure", "resend", ClientSendFailures.facts(failure.code, failure.peer, self.labels), slot: "failure")?.fields else { return }
            let retries = spec["retry"]?.isTruthy == true
            self.app.ask(ClientSendFailures.question(spec, cancel: self.labels.text("Alert.Cancel"))) { [weak self] answer in
                guard let self, answer != "cancel" else { return }
                if retries, answer == "ok", failure.isPaid { return self.pages.unavailable() }
                let _ = (postbox.transaction { ClientSendFailures.group($0, id) } |> deliverOnMainQueue).start(next: { [weak self] ids in
                    guard let self, !ids.isEmpty else { return }
                    if retries, answer == "ok" {
                        let _ = resendMessages(account: self.account, messageIds: ids).start()
                    } else {
                        self.remove(ids)
                    }
                })
            }
        })
    }

    func history(_ history: ClientHistory, refused code: String) {
        guard self.history === history,
              let spec = menus.value("chat.send-failure", "classify", ClientSendFailures.facts(code, history.peer, labels), slot: "failure")?.fields else { return }
        app.ask(ClientDialog(title: spec["title"]?.asString ?? "", text: spec["text"]?.asString ?? code, third: spec["more"]?.asString ?? "", single: true)) { [weak self] in
            if $0 == "third" { self?.app.visit("tg://resolve?domain=spambot") }
        }
    }
}
