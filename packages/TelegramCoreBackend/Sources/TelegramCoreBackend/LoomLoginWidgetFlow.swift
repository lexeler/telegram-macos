import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

protocol LoomLoginRequests {
    func requestLogin() -> Signal<MessageActionUrlAuthResult, NoError>
    func checkLogin(code: String) -> Signal<Bool, NoError>?
    func acceptLogin(write: Bool, phone: Bool, code: String?) -> Signal<MessageActionUrlAuthResult, MessageActionUrlAuthError>
    func declineLogin()
}

struct LoomLoginEngine: LoomLoginRequests {
    let engine: TelegramEngine
    let subject: MessageActionUrlSubject

    private var url: String? {
        if case let .url(url, _) = subject { return url }
        return nil
    }

    func requestLogin() -> Signal<MessageActionUrlAuthResult, NoError> { engine.messages.requestMessageActionUrlAuth(subject: subject) }

    func checkLogin(code: String) -> Signal<Bool, NoError>? { url.map { engine.messages.checkUrlAuthMatchCode(url: $0, matchCode: code) } }

    func acceptLogin(write: Bool, phone: Bool, code: String?) -> Signal<MessageActionUrlAuthResult, MessageActionUrlAuthError> {
        engine.messages.acceptMessageActionUrlAuth(subject: subject, allowWriteAccess: write, sharePhoneNumber: phone, matchCode: code)
    }

    func declineLogin() {
        if let url { _ = engine.messages.declineUrlAuth(url: url).startStandalone() }
    }
}

enum LoomLoginWidgetFlow {
    typealias Bot = (title: String, avatar: String)

    static func prompt(domain: String, bot: Bot, client: MessageActionUrlAuthResult.ClientData?, flags: MessageActionUrlAuthResult.Flags, codes: [String]?) -> Value {
        .record([
            "domain": .string(domain),
            "bot": .string(bot.title),
            "avatar": .string(bot.avatar),
            "client": client.map {
                .record([
                    "isApp": .bool($0.isApp), "appName": $0.appName.map(Value.string) ?? .null,
                    "platform": .string($0.platform), "browser": .string($0.browser),
                    "ip": .string($0.ip), "region": .string($0.region),
                ])
            } ?? .null,
            "write": .bool(flags.contains(.requestWriteAccess)),
            "phone": .bool(flags.contains(.requestPhoneNumber)),
            "codeFirst": .bool(flags.contains(.showMatchCodesFirst)),
            "codes": codes.map { .list($0.map(Value.string)) } ?? .null,
        ])
    }

    static func write(_ requestWrite: LoomWriteRequest, _ call: LoomCall, _ requests: any LoomLoginRequests, _ bot: @escaping (Peer) -> Bot) {
        var settled = false
        func finish(_ body: () -> Void) {
            guard !settled else { return }
            settled = true
            body()
        }
        func status(_ name: String, _ url: String? = nil) -> Value { .record(["status": .string(name), "url": url.map(Value.string) ?? .null]) }
        let disposable: Disposable
        switch requestWrite.fields {
        case .loginWidgetRefresh:
            disposable = (requests.requestLogin() |> deliverOnMainQueue).start(next: { result in
                if case let .request(domain, peer, client, flags, codes, _) = result {
                    finish { call.reply(prompt(domain: domain, bot: bot(peer), client: client, flags: flags, codes: codes)) }
                } else {
                    finish { call.fail("failed") }
                }
            }, completed: { finish { call.fail("failed") } })
        case .loginWidgetVerify(_, let code):
            guard let check = requests.checkLogin(code: code) else { return call.fail("failed") }
            disposable = (check |> deliverOnMainQueue).start(next: { verified in
                finish { call.reply(.bool(verified)) }
            }, completed: { finish { call.fail("failed") } })
        case .loginWidgetAccept(_, let write, let phone, let code):
            disposable = (requests.acceptLogin(write: write, phone: phone, code: code) |> deliverOnMainQueue).start(next: { result in
                switch result {
                case let .accepted(url): finish { call.reply(status("accepted", url)) }
                case .default: finish { call.reply(status("failed")) }
                case .request: finish { call.reply(status("ignored")) }
                }
            }, error: { _ in finish { call.reply(status("failed")) } }, completed: { finish { call.reply(status("ignored")) } })
        default:
            return call.fail("unsupported")
        }
        call.onCancel {
            settled = true
            disposable.dispose()
        }
    }
}
