import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientPicker {
    struct Choice {
        let id: String
        let title: String
        let avatar: String
    }

    struct Request {
        typealias Confirmation = ([Peer], @escaping (Bool) -> Void) -> Void

        var title: String
        var kinds: Set<String>
        var excluded: Set<PeerId> = []
        var isMultiple = false
        var offersOwn = false
        var choices: [Choice] = []
        var chosen: Set<String> = []
        var selected: [Peer] = []
        var limit = 0
        var limitText = ""
        var bot: BotPeerRequest?
        var confirm: Confirmation?
    }

    private static let recent = 100
    private(set) var peers: [PeerId: Peer] = [:]
    private let request: Request
    private let account: Account
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let query = ValuePromise("", ignoreRepeated: true)
    private let finding = MetaDisposable()

    init(_ request: Request, account: Account, labels: ClientLabels, avatars: ClientAvatars) {
        (self.request, self.account, self.labels, self.avatars) = (request, account, labels, avatars)
    }

    deinit { finding.dispose() }

    static func offered(_ peers: [Peer], _ request: Request, own: PeerId) -> [Peer] {
        var seen: Set<PeerId> = request.offersOwn ? [] : [own]
        return peers.filter { peer in
            guard !request.excluded.contains(peer.id), !peer.isDeleted, seen.insert(peer.id).inserted else { return false }
            if let bot = request.bot { return bot.allows(peer) }
            if let user = peer as? TelegramUser { return request.kinds.contains(user.botInfo == nil ? "contacts" : "bots") }
            guard let channel = peer as? TelegramChannel else { return peer is TelegramGroup && request.kinds.contains("groups") }
            if case .broadcast = channel.info { return request.kinds.contains("channels") }
            return !channel.isMonoForum && request.kinds.contains("groups")
        }
    }

    var state: [String: Value] {
        let chosen = request.choices.enumerated().filter { request.chosen.contains($0.element.id) }.map { choice($0.element, $0.offset) }
        return ["initialPeerIds": .list(request.selected.map { .string(String($0.id.toInt64())) }),
                "initData": ["ready": true, "selected": .list(chosen), "limit": .int(request.isMultiple ? request.limit : 1), "okTitle": .string(labels.text("Modal.OK")), "preventsConcurrent": .bool(request.bot != nil), "isNewGroup": false, "maxGroupMembers": 0, "maxSupergroupMembers": 0]]
    }

    func picked(_ result: Value) -> [String] { result.asList?.compactMap(\.asString) ?? [] }

    func install(_ libraries: LoomLibraries, limited: @escaping (String) -> Void, unavailable: @escaping () -> Void) {
        libraries.implementSource("peers.list") { [self] _, _, emit in
            emit(.list(request.selected.map { peer in
                let user = peer as? TelegramUser
                return ["id": .string(String(peer.id.toInt64())), "kind": user == nil ? "group" : "user", "title": .string(labels.title(peer)), "firstName": .string(isOwn(peer) ? labels.title(peer) : user?.firstName ?? ""), "lastName": .string(user?.lastName ?? ""),
                        "avatar": .string(avatar(peer))]
            }))
            return {}
        }
        libraries.implementAsync("peers.cache") { _, call in call.reply() }
        libraries.implementAsync("ui.request") { [self] arguments, call in
            let command = arguments.first?.asList ?? []
            switch command.first?.asString {
            case "search": query.set(command.last?.asString ?? "")
            case "limitReached": limited(request.limitText)
            case "action": unavailable()
            case "confirm" where command.count == 3:
                let reply = { (accepted: Bool) in call.send(command[1].asString ?? "", [.bool(accepted), command[2]]) }
                if let confirm = request.confirm { confirm(picked(command[2]).compactMap(Int64.init).compactMap { self.peers[PeerId($0)] }, reply) } else { reply(true) }
            default: break
            }
            call.reply()
        }
    }

    func start(_ screen: Screen) {
        let account = account
        let found = query.get() |> mapToSignal { text -> Signal<([Peer], Bool), NoError> in
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard text.isEmpty else { return account.postbox.searchPeers(query: text) |> map { ($0.compactMap(\.chatMainPeer), true) } }
            return account.viewTracker.tailChatListView(groupId: .root, count: Self.recent) |> map { view, _ in
                (view.entries.reversed().compactMap { entry -> Peer? in
                    guard case let .MessageEntry(data) = entry else { return nil }
                    return data.renderedPeer.chatMainPeer
                }, false)
            }
        }
        finding.set((found |> deliverOnMainQueue).start(next: { [weak self, weak screen] in self?.show($0, searched: $1, on: screen) }))
    }

    private func requirements(_ bot: BotPeerRequest) -> Value {
        bot.requirements { [labels] in labels.right($0.id, isGroup: $1) }
    }

    private func show(_ found: [Peer], searched: Bool, on screen: Screen?) {
        let offered = Self.offered(found, request, own: account.peerId)
        for peer in offered { peers[peer.id] = peer }
        let count = request.choices.count
        let empty: Value
        if let bot = request.bot, !searched {
            empty = ["id": "botRequestEmpty", "kind": "botRequestEmpty", "index": 0, "requirements": requirements(bot)]
        } else {
            empty = ["id": "empty", "kind": "searchEmpty", "index": .int(count + 2), "icon": "icon.emptySearch", "iconWidth": 84, "iconHeight": 82]
        }
        let wanted: [Value] = request.bot.flatMap { searched && $0.hasRequirements ? [["id": "requirements", "kind": "requirements", "index": -10, "requirements": requirements($0)]] : nil } ?? []
        let types = count == 0 ? wanted : [separator("SelectPeers.UserTypes", 0)] + request.choices.enumerated().map { choice($0.element, $0.offset) } + [separator("SelectPeers.Chats", count + 1)]
        let rows = types + (offered.isEmpty ? [empty] : offered.enumerated().map { row($0.element, $0.offset + count + 2) })
        screen?.change(0) { runtime in
            runtime.set("list", ["ready": true, "revision": 0, "items": .list(rows)])
            runtime.handle("change", ["list"])
        }
    }

    private func separator(_ title: String, _ index: Int) -> Value { ["id": .string("separator:\(index)"), "kind": "separator", "index": .int(index), "title": .string(labels.text(title))] }

    private func isOwn(_ peer: Peer) -> Bool { peer.id == account.peerId }

    private func avatar(_ peer: Peer) -> String { isOwn(peer) ? ClientAvatars.saved : avatars.name(peer) }

    private func choice(_ choice: Choice, _ index: Int) -> Value {
        ["id": .string("choice:" + choice.id), "kind": "peer", "index": .int(index + 1), "peerId": .string(choice.id), "title": .string(choice.title), "shortTitle": .string(choice.title), "avatar": .string(choice.avatar), "enabled": true, "ignoreStatus": true, "actions": []]
    }

    private func row(_ peer: Peer, _ index: Int) -> Value {
        let id = String(peer.id.toInt64()), user = peer as? TelegramUser
        return ["id": .string("peer:" + id), "kind": "peer", "index": .int(index), "peerId": .string(id), "title": .string(labels.title(peer)), "shortTitle": .string(isOwn(peer) ? labels.title(peer) : user?.firstName ?? labels.person(peer)), "avatar": .string(avatar(peer)),
                "enabled": true, "ignoreStatus": true, "actions": [], "verified": .bool(peer.isVerified), "premium": .bool(peer.isPremium), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake)]
    }
}

extension ClientPages {
    func pick(_ request: ClientPicker.Request, cancelled: @escaping () -> Void = {}, _ done: @escaping ([String], [PeerId: Peer]) -> Void) {
        let picker = ClientPicker(request, account: account.account, labels: labels, avatars: avatars)
        guard let screen = make("app.peer_picker", picker.state, extend: { [weak self] in picker.install($0, limited: { self?.ask(ClientDialog(text: $0, single: true)) }, unavailable: { self?.unavailable() }) }) else {
            cancelled()
            return
        }
        picker.start(screen)
        show(screen, title: request.title, button: request.isMultiple ? "Modal.OK" : nil, focus: ["search"], cancelled: cancelled) { done(picker.picked($0), picker.peers) }
    }
}
