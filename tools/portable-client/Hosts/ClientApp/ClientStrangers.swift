import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientStranger {
    enum Bar: String {
        case contact, report, invitedBot, request, share

        var document: String { self == .request ? "chat.header.requestchat" : "chat.header.actions" }
    }

    let chat: PeerId
    let person: Peer
    let settings: PeerStatusSettings
    let facts: ChatHeaderFacts

    init?(_ view: PeerView, topic: MessageHistoryThreadData? = nil, isThread: Bool = false, account: PeerId) {
        guard let peer = view.peers[view.peerId], let person = peerViewMainPeer(view), let settings = Self.settings(view.cachedData), !settings.flags.isEmpty else { return nil }
        (chat, self.person, self.settings) = (peer.id, person, settings)
        let user = view.cachedData as? CachedUserData, channel = peer as? TelegramChannel
        facts = ChatHeaderFacts(width: 0, mode: isThread ? "thread" : "history", peerId: String(peer.id.toInt64()), accountId: String(account.toInt64()), peer: true, mainPeer: true, bot: (person as? TelegramUser)?.botInfo != nil,
                                blocked: user?.isBlocked == true, restricted: peer.restrictionText(platform: "all", contentSettings: .default) != nil, fee: settings.paidMessageStars != nil,
                                channel: channel.map { .init(admin: $0.adminRights != nil, creator: $0.flags.contains(.isCreator)) }, topic: topic.map { .init(closed: $0.isClosed, owned: $0.isOwnedByMe) },
                                status: .init(settings, addable: user != nil && !view.peerIsContact))
    }

    private static func settings(_ data: CachedPeerData?) -> PeerStatusSettings? {
        (data as? CachedUserData)?.peerStatusSettings ?? (data as? CachedChannelData)?.peerStatusSettings ?? (data as? CachedGroupData)?.peerStatusSettings
    }

    var isPerson: Bool { person is TelegramUser }
    var isInvitedBot: Bool { facts.bot && settings.botInviterId != nil }

    func record(_ bar: Bar, _ plan: [String: Value], labels: ClientLabels) -> LoomRecord {
        let autoArchived = settings.contains(.autoArchived)
        switch bar {
        case .contact: return ChatPeerPanelRecords.contact(canBlock: plan["blockContact"]?.isTruthy == true, autoArchived: autoArchived, title: labels.brief(person))
        case .report: return ChatPeerPanelRecords.report(autoArchived: autoArchived)
        case .invitedBot: return ChatPeerPanelRecords.report(autoArchived: autoArchived, invitedBot: settings.invitedBotActions(allowsBlock: plan["allowBlock"]?.isTruthy == true))
        case .share: return ChatPeerPanelRecords.share(height: ClientStrangers.height)
        case .request: return ChatPeerPanelRecords.request(requester: labels.person(person), chat: settings.requestChatTitle ?? "", isChannel: settings.requestChatIsChannel == true, date: settings.requestChatDate ?? 0)
        }
    }

    func reportQuestion(_ labels: ClientLabels) -> String {
        labels.text(labels.isGroup(person) ? "Chat.Confirm.ReportSpam.Group" : person is TelegramChannel ? "Chat.Confirm.ReportSpam.Channel" : "Chat.Confirm.ReportSpam")
    }
}

final class ClientStrangers {
    static let height = 36.0

    private unowned let app: ClientApp
    private let account: Account
    private let labels: ClientLabels
    private let pages: ClientPages
    private let watching = MetaDisposable()
    private weak var history: ClientHistory?
    private var screens: [String: Screen] = [:]
    private var answer: [String: Value]?
    private var shown: (stranger: ClientStranger, bar: ClientStranger.Bar, record: LoomRecord)?
    private var pending: [PeerId: String] = [:]
    var left: (PeerId) -> Void = { _ in }
    var share: (ClientHistory) -> Void = { _ in }

    private var engine: TelegramEngine { pages.account.engine }
    private var safety: ChatPeerSafety { pages.account.safety }
    var bar: ClientStranger.Bar? { shown?.bar }

    init(_ app: ClientApp, account: Account, labels: ClientLabels, pages: ClientPages) {
        (self.app, self.account, self.labels, self.pages) = (app, account, labels, pages)
    }

    deinit { watching.dispose() }

    func follow(_ history: ClientHistory?) {
        self.history = history
        watching.set(nil)
        show(nil)
        guard let history, !history.isScheduled, history.peerId != account.peerId else { return }
        let place = history.place
        watching.set((combineLatest(account.viewTracker.peerView(place.peerId), history.thread?.data ?? .single(nil)) |> deliverOnMainQueue).start(next: { [weak self, own = account.peerId] view, topic in
            self?.show(ClientStranger(view, topic: topic, isThread: place.threadId != nil, account: own))
        }))
    }

    private func screen(_ id: String) -> Screen? {
        if let known = screens[id] { return known }
        do {
            let made = try app.screen(id, background: "card", libraries: { _ in })
            made.emitted = { [weak self] name, arguments in self?.handle(name, arguments) ?? false }
            screens[id] = made
            return made
        } catch {
            Log.warn("\(error)")
            return nil
        }
    }

    func plan(_ facts: ChatHeaderFacts) -> [String: Value]? {
        defer { answer = nil }
        guard let facts = try? LoomValueEncoder.encode(facts), screen("chat.screen")?.send("panels", [facts]) == true else { return nil }
        return answer
    }

    private func show(_ stranger: ClientStranger?) {
        guard let stranger, let plan = plan(stranger.facts), let bar = plan["panel"]?.asString.flatMap(ClientStranger.Bar.init), let screen = screen(bar.document) else {
            guard shown != nil else { return }
            shown = nil
            app.place(nil, "stranger")
            return app.show(["stranger": false])
        }
        shown = (stranger, bar, stranger.record(bar, plan, labels: labels))
        push(to: screen)
        app.place(screen, "stranger")
        app.show(["stranger": true])
    }

    private func push(to screen: Screen) {
        guard var panel = shown?.record, let chat = shown?.stranger.chat else { return }
        let dismiss = screen.images.size("icon.chatHeaderDismiss") ?? .zero
        panel["dismissIcon"] = ["width": .double(Double(dismiss.width)), "height": .double(Double(dismiss.height)), "scale": .double(screen.scale)]
        panel["pending"] = .string(pending[chat] ?? "")
        screen.show(["panel": .record(panel)])
    }

    private func handle(_ name: String, _ arguments: [Value]) -> Bool {
        if name == "screenResult" {
            answer = arguments.first?.fields
            return true
        }
        guard let stranger = shown?.stranger else { return false }
        switch name {
        case "addContact": add(stranger)
        case "blockContact": block(stranger)
        case "reportSpam": stranger.isInvitedBot ? reportInvitation(stranger) : block(stranger)
        case "unarchive": let _ = engine.returnFromArchive(stranger.chat, threadId: history?.place.threadId).start()
        case "shareContact":
            if let history { share(history) }
            dismiss(stranger)
        case "dismiss": dismiss(stranger)
        case "requestChat": break
        default: return false
        }
        return true
    }

    private func dismiss(_ stranger: ClientStranger) { let _ = engine.peers.dismissPeerStatusOptions(peerId: stranger.chat).start() }

    private func add(_ stranger: ClientStranger) {
        guard let form = pages.make("chat.newcontact", ["peerId": .string(String(stranger.person.id.toInt64()))]) else { return }
        pages.show(form, button: "Navigation.Done", focus: ["firstName"], size: CGSize(width: 360, height: 520))
    }

    private func block(_ stranger: ClientStranger) {
        guard pending[stranger.chat] == nil else { return }
        guard stranger.isPerson else { return report(stranger) }
        let name = labels.brief(stranger.person), question = labels.text("BlockContact.Title", name)
        if stranger.isInvitedBot {
            let title = labels.text("Chat.Controller.BlockBot")
            return app.ask(ClientDialog(title: title, text: question, ok: title, cancel: labels.text("Modal.Cancel"))) { [weak self] in
                if let self, $0 == "ok" { self.run("block", stranger, self.safety.block(stranger.person.id)) }
            }
        }
        let options = ["BlockContact.Options.Report", "BlockContact.Options.DeleteChat"].map { ["title": .string(labels.text($0)), "editable": true] as Value }
        guard let form = pages.make("input.options", ["button": ["title": .string(labels.text("BlockContact.Options.Action", name))], "description": .string(question), "options": .list(options), "selection": [true, true]]) else { return }
        pages.show(form, title: labels.text("BlockContact.Options.Title"), button: "BlockContact.Options.Action", size: CGSize(width: 340, height: 300)) { [weak self] in
            guard let self, let picked = $0.asList, picked.count == 2 else { return }
            let deletes = picked[1].isTruthy
            self.run("block", stranger, self.safety.block(stranger.person.id, in: stranger.chat, reports: picked[0].isTruthy, deletes: deletes)) { [weak self] in if deletes { self?.left(stranger.chat) } }
        }
    }

    private func report(_ stranger: ClientStranger) {
        app.ask(ClientDialog(title: labels.text("Chat.Confirm.ReportSpam.Header"), text: stranger.reportQuestion(labels), ok: labels.text("Message.Context.Report"), cancel: labels.text("Modal.Cancel"))) { [weak self] in
            if let self, $0 == "ok" { self.run("block", stranger, self.safety.reportSpam(stranger.chat) |> ignoreValues) { [weak self] in self?.left(stranger.chat) } }
        }
    }

    private func reportInvitation(_ stranger: ClientStranger) {
        guard pending[stranger.chat] == nil else { return }
        app.ask(ClientDialog(title: labels.text("Chat.Confirm.ReportSpam.Header"), text: labels.text("Chat.Controller.ReportThePersonWhoInvitedYouToThisBot"), ok: labels.text("Message.Context.Report"), cancel: labels.text("Modal.Cancel"))) { [weak self] in
            guard let self, $0 == "ok" else { return }
            let request = self.safety.reportInvitation(stranger.chat) |> deliverOnMainQueue |> beforeNext { [weak self] accepted in
                if let self { self.app.toast(self.labels.text(accepted ? "Chat.Controller.InvitationReported" : "UnknownError")) }
            }
            self.run("report", stranger, request |> ignoreValues)
        }
    }

    private func run(_ button: String, _ stranger: ClientStranger, _ request: Signal<Never, NoError>, _ done: @escaping () -> Void = {}) {
        guard pending[stranger.chat] == nil else { return }
        wait(stranger.chat, for: button)
        let _ = (request |> deliverOnMainQueue).start(completed: { [weak self] in
            self?.wait(stranger.chat, for: nil)
            done()
        })
    }

    private func wait(_ chat: PeerId, for button: String?) {
        pending[chat] = button
        if let screen = shown.flatMap({ screens[$0.bar.document] }) { push(to: screen) }
    }
}
