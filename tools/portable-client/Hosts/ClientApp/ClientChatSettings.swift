import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientChatSettings {
    private let account: Account
    private let requests: LoomChatSettingsRequests
    private let reactions: Signal<AvailableReactions?, NoError>

    init(_ account: Account, requests: LoomChatSettingsRequests, reactions: Signal<AvailableReactions?, NoError>) {
        (self.account, self.requests, self.reactions) = (account, requests, reactions)
    }

    private func view(_ id: PeerId) -> Signal<PeerView, NoError> { account.viewTracker.peerView(id, updateData: true) |> deliverOnMainQueue }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<LoomAppDataUpdate, NoError>? {
        func peer(_ id: String, _ value: @escaping (PeerView) -> LoomAppDataUpdate) -> Signal<LoomAppDataUpdate, NoError>? {
            Int64(id).map { view(PeerId($0)) |> map(value) |> distinctUntilChanged(isEqual: { $0.value == $1.value }) }
        }
        switch fields {
        case let .historyVisibility(id): return peer(id) { LoomAppDataUpdate(LoomAppDataChatSettings.historyVisibility($0)) }
        case let .discussionLink(id): return peer(id) { LoomAppDataChatSettings.discussionLink($0, isVisible: { _ in true }) }
        case .discussionCandidates: return requests.discussionCandidates() |> map { LoomAppDataChatSettings.candidates($0, isVisible: { _ in true }) }
        case .availableReactions: return reactions |> map(LoomAppDataChatSettings.availableReactions)
        default: return nil
        }
    }

    func write(_ fields: LoomWriteRequest.Fields, _ call: LoomCall) -> Bool {
        func finish<T, E>(_ signal: Signal<T, E>, value: @escaping (T) -> Value = { _ in .null }, error: @escaping (E) -> Value = { _ in "failed" }) {
            call.waiveTimeout()
            call.onCancel((signal |> deliverOnMainQueue).start(next: { call.reply(value($0)) }, error: { call.fail(error($0)) }, completed: { call.reply(.null) }).dispose)
        }
        func peer(_ id: String) -> PeerId { PeerId(Int64(id) ?? 0) }
        switch fields {
        case let .upgradeGroup(id): finish(requests.upgradeGroup(peer(id)), value: { .string(String($0.toInt64())) }, error: { .string(LoomAppDataChatSettings.reason($0)) })
        case let .setHistoryVisible(id, isVisible): finish(requests.setHistoryVisible(peer(id), isVisible))
        case let .unlinkDiscussion(id): finish(LoomAppDataChatSettings.unlink(view(peer(id)), requests))
        case let .setDiscussionLink(channel, group, showsHistory):
            finish(LoomAppDataChatSettings.link(peer(channel), to: group.isEmpty ? nil : peer(group), showsHistory: showsHistory, requests), value: { .bool($0) }, error: \.value)
        case let .setReactions(id, fields):
            guard let settings = LoomAppDataChatSettings.reactions(fields) else { call.fail("invalid"); return true }
            finish(requests.setReactions(peer(id), settings), error: { .string(LoomAppDataChatSettings.reason($0)) })
        default: return false
        }
        return true
    }

    func allowed(_ id: PeerId) -> Signal<PeerAllowedReactions?, NoError> { view(id) |> take(1) |> map { LoomAppDataChatSettings.allowed($0.cachedData) } }
}

extension ClientPages {
    func openDiscussion(_ id: PeerId) { openChatSettings("channel.discussion", ["peerId": .string(String(id.toInt64()))]) }

    func openHistory(_ id: PeerId) { openChatSettings("peerinfo.prehistory", ["peerId": .string(String(id.toInt64())), "group": .bool(id.namespace == Namespaces.Peer.CloudGroup)], button: "Navigation.Done") }

    func openReactions(_ id: PeerId) {
        let editor = top
        let _ = (account.chatSettings.allowed(id) |> deliverOnMainQueue).start(next: { [weak self] allowed in
            guard let self, let allowed, self.top === editor else { return }
            var state: [String: Value] = ["peer": .string(String(id.toInt64())), "disabled": .bool(allowed == .empty)]
            if case let .limited(reactions) = allowed { state["limited"] = .list(reactions.map { .string(ClientReactions.id($0)) }) }
            self.openChatSettings("peerinfo.reactions", state, button: "Modal.Save")
        })
    }

    private func openChatSettings(_ id: String, _ state: [String: Value], button: String? = nil) {
        guard let screen = make(id, state, extend: { [weak self] in self?.connectChatSettings($0) }) else { return }
        if id == "peerinfo.reactions" { screen.resized = { [weak screen] in screen?.show(["width": .double(Double($0.width))]) } }
        push(id, screen, button: button)
    }

    private func connectChatSettings(_ libraries: LoomLibraries) {
        libraries.implementAction("ui.open") { [weak self] arguments, _ in
            guard let self, arguments.first == "channel.inactive", arguments.count > 1, let reason = arguments[1].fields?["reason"]?.asString else { return self?.unavailable() ?? () }
            self.ask(ClientDialog(text: self.labels.text(reason), single: true))
        }
        libraries.implementAction("ui.modal") { [weak self] arguments, call in
            guard let self, arguments.count > 2, arguments[0] == "channel.discussion.set", let event = arguments[2].asString else { return self?.unavailable() ?? () }
            let state = arguments[1].fields?.reduce(into: [String: Value]()) { $0[$1.key] = $1.value } ?? [:]
            guard let screen = self.make("channel.discussion.set", state, background: "card") else { return }
            self.show(screen, title: self.labels.text("DiscussionController.Channel.Title"), button: "Discussion.Set.Modal.OK", size: CGSize(width: 300, height: 330), cancelled: { call.send(event, [false]) }) { call.send(event, [$0]) }
        }
        libraries.implementAction("ui.done") { [weak self] arguments, call in
            guard let self, let screen = call.origin as? Screen, self.top === screen else { return }
            guard let group = arguments.first?.asString.flatMap({ Int64($0) }).map({ PeerId($0) }) else { return self.close(screen) }
            self.clear()
            self.chat(group)
            self.profile(group)
        }
        libraries.implementAction("navigate.back") { [weak self] _, call in self?.close(call.origin as? Screen) }
        libraries.implementAction("navigate.openChat") { [weak self] arguments, _ in if let id = arguments.first?.asString.flatMap({ Int64($0) }) { self?.chat(PeerId(id)) } }
    }
}
