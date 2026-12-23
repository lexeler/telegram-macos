import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientReportOption {
    let id: Data
    let text: String
}

enum ClientReportStep {
    case options(title: String, [ClientReportOption])
    case comment(optional: Bool, id: Data)
    case sent
}

protocol ClientReports {
    func send(_ message: MessageId, option: Data?, comment: String?) -> Signal<ClientReportStep, ReportContentError>
}

struct ClientEngineReports: ClientReports {
    let messages: TelegramEngine.Messages

    init(_ engine: TelegramEngine) { messages = engine.messages }

    func send(_ message: MessageId, option: Data?, comment: String?) -> Signal<ClientReportStep, ReportContentError> {
        messages.reportContent(subject: .messages([message]), option: option, message: comment) |> map { result in
            switch result {
            case let .options(title, options): .options(title: title, options.map { ClientReportOption(id: $0.option, text: $0.text) })
            case let .addComment(optional, id): .comment(optional: optional, id: id)
            case .reported: .sent
            }
        }
    }
}

struct ClientSampleReports: ClientReports {
    private static let reasons = [("spam", "Spam"), ("violence", "Violence"), ("fake", "Fake account"), ("other", "Other")]
    private static let fakes = [("me", "It pretends to be me"), ("company", "It pretends to be a company")]

    func send(_ message: MessageId, option: Data?, comment: String?) -> Signal<ClientReportStep, ReportContentError> {
        .single(Self.answer(option.map { String(decoding: $0, as: UTF8.self) }, comment)) |> delay(0.3, queue: .mainQueue())
    }

    private static func answer(_ option: String?, _ comment: String?) -> ClientReportStep {
        func options(_ title: String, _ list: [(String, String)]) -> ClientReportStep { .options(title: title, list.map { ClientReportOption(id: Data($0.0.utf8), text: $0.1) }) }
        switch option {
        case nil: return options("What is wrong with this message?", reasons)
        case "fake": return options("Fake account", fakes)
        case "other" where comment == nil: return .comment(optional: false, id: Data("other".utf8))
        default: return .sent
        }
    }
}

enum ClientReportRules {
    static func allows(_ message: Message, _ peer: Peer?, account: PeerId) -> Bool {
        guard message.id.namespace != Namespaces.Message.Local, !Namespaces.Message.allScheduled.contains(message.id.namespace), !message.flags.contains(.Failed), !message.flags.contains(.Sending),
              message.flags.contains(.Incoming), message.author?.id != account else { return false }
        return peer is TelegramChannel || peer is TelegramGroup || (peer as? TelegramUser)?.botInfo != nil
    }
}

extension ClientPages {
    private static let report = "report.complicated"

    func report(_ message: MessageId, isOpen: @escaping () -> Bool) {
        let reports = account.reports, page = top
        let isWanted = { [weak self] in self.map { $0.top === page && !$0.hasModal } == true && isOpen() }
        reporting.set((reports.send(message, option: nil, comment: nil) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            switch result {
            case let .options(title, options):
                guard isWanted() else { return }
                let heading = Value.string(title), page = Self.page(options, titled: "")
                self.showReport(["title": .string(self.labels.text("Report.Complicated.Message.Title")), "heading": heading, "info": .null, "page": page], message) { [weak self] in self?.comment($0, message) }
            case .sent: self.reported(true)
            case .comment: break
            }
        }, error: { [weak self] _ in if isWanted() { self?.reported(false) } }))
    }

    private static func page(_ options: [ClientReportOption], titled title: String) -> Value {
        ["kind": "list", "title": .string(title), "options": .list(options.map { ["id": .string($0.id.base64EncodedString()), "text": .string($0.text)] })]
    }

    private static func option(_ value: Value?) -> ClientReportOption? {
        guard let fields = value?.fields, let id = fields["id"]?.asString.flatMap({ Data(base64Encoded: $0) }), let text = fields["text"]?.asString else { return nil }
        return ClientReportOption(id: id, text: text)
    }

    private func showReport(_ state: [String: Value], _ message: MessageId, isAbove: Bool = false, _ done: @escaping (Value) -> Void) {
        let answers = DisposableSet()
        let screen = make(Self.report, state) { [weak self] libraries in
            libraries.implementAsync("ui.request") { arguments, call in
                guard let self, let request = arguments.first?.asList, request.first == "choose", let option = Self.option(request.last), let screen = call.origin as? Screen else { return call.reply(["received": false]) }
                call.waiveTimeout()
                answers.add(self.choose(option, message, on: screen) { call.reply($0) })
            }
            libraries.implementAction("ui.push") { arguments, call in
                guard let self, let screen = call.origin as? Screen, self.isTop(screen), arguments.count > 1, arguments[0].asString == Self.report, let fields = arguments[1].fields else { return }
                let state = fields.reduce(into: [String: Value]()) { $0[$1.key] = $1.value }
                self.showReport(state, message, isAbove: true) { [weak screen] in _ = screen?.send("finish", [$0]) }
            }
            libraries.implementAction("ui.publish") { arguments, call in self?.finish(arguments.first ?? .null, call.origin as? Screen) }
        }
        guard let screen else { return }
        show(screen, title: state["title"]?.asString ?? "", focus: ["comment"], isAbove: isAbove, cancelled: { answers.dispose() }, done)
    }

    private func choose(_ option: ClientReportOption, _ message: MessageId, on screen: Screen, _ reply: @escaping (Value) -> Void) -> Disposable {
        (account.reports.send(message, option: option.id, comment: nil) |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak screen] result in
            guard let self, let screen else { return }
            var page = Value.null
            switch result {
            case let .options(_, options): page = Self.page(options, titled: option.text)
            case let .comment(optional, id): page = ["kind": "comment", "title": .string(option.text), "optional": .bool(optional), "id": .string(id.base64EncodedString())]
            case .sent: self.reported(true)
            }
            reply(["received": .bool(self.isTop(screen)), "page": page])
        }, error: { [weak self] _ in
            self?.reported(false)
            reply(["received": true, "page": .null])
        })
    }

    private func comment(_ value: Value, _ message: MessageId) {
        guard let option = Self.option(value) else { return }
        let _ = (account.reports.send(message, option: option.id, comment: option.text) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] in if case .sent = $0 { self?.reported(true) } }, error: { [weak self] _ in self?.reported(false) })
    }

    private func reported(_ sent: Bool) { sent ? toast(labels.text("ChatMessage.Sponsored.Report.Success")) : ask(ClientDialog(text: labels.text("UnknownError"), single: true)) }
}
