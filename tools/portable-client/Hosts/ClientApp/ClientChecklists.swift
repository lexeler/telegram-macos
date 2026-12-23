import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientChecklists {
    private let engine: TelegramEngine
    private let sample: Postbox?
    private let failed: () -> Void
    private let watching = MetaDisposable()
    private(set) var limit = 30

    init(_ engine: TelegramEngine, sample: Postbox?, failed: @escaping () -> Void) {
        (self.engine, self.sample, self.failed) = (engine, sample, failed)
        watching.set((engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()) |> deliverOnMainQueue).start(next: { [weak self] in
            self?.limit = ClientAccount.configValue($0.data?["todo_items_max"]).asInt ?? 30
        }))
    }

    deinit { watching.dispose() }

    func perform(_ fields: LoomActionRequest.Fields) -> Bool {
        guard case let .updateChecklist(peer, id, append, draft) = fields else { return false }
        guard let peer = Int64(peer), let id = Int32(exactly: id), case let .record(draft) = draft else { return true }
        change(MessageId(peerId: PeerId(peer), namespace: Namespaces.Message.Cloud, id: id)) {
            ChecklistChange(draft, to: $0, append: append) { LoomInputRichText.messageEntities($0, $1) }
        }
        return true
    }

    func remove(_ task: Int32, from id: MessageId) {
        change(id) { list in
            let kept = list.items.filter { $0.id != task }
            return kept.isEmpty || kept.count == list.items.count ? nil : .replace(list.withUpdated(items: kept))
        }
    }

    private func change(_ id: MessageId, _ make: @escaping (TelegramMediaTodo) -> ChecklistChange?) {
        let _ = (engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id)) |> deliverOnMainQueue).start(next: { [self] message in
            guard let message = message?._asMessage(), let list = ClientTodo(message)?.list, let change = make(list) else { return failed() }
            if let sample { return ClientSample.change(sample, id, change) }
            switch change {
            case let .append(items):
                let _ = (engine.messages.appendTodoMessageItems(messageId: id, items: items) |> deliverOnMainQueue).start(error: { [self] _ in
                    failed()
                    let _ = engine.messages.getMessagesLoadIfNecessary([id], strategy: .cloud(skipLocal: true)).start()
                })
            case let .replace(list):
                let media = AnyMediaReference.message(message: MessageReference(message), media: list)
                let _ = (engine.messages.requestEditMessage(messageId: id, text: "", media: .update(media), entities: nil, richText: nil, inlineStickers: [:]) |> deliverOnMainQueue).start(error: { [self] _ in failed() })
            }
        })
    }

    static func message(_ list: TelegramMediaTodo, threadId: Int64?, reply: MessageId?) -> EnqueueMessage {
        .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: list), threadId: threadId, replyToMessageId: reply.map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) },
                 replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
    }

    static func facts(_ message: Message, task: Int32?, account: PeerId, limit: Int, premium: Bool) -> [String: Value] {
        guard message.id.namespace == Namespaces.Message.Cloud, let todo = ClientTodo(message) else { return [:] }
        let mine = message.author?.id == account
        var facts: [String: Value] = ["premium": .bool(premium), "addTask": .bool((mine || todo.list.flags.contains(.othersCanAppend)) && todo.items.count < limit)]
        if let task, let item = todo.items.first(where: { $0.task.id == task }) {
            let date = todo.list.completions.first { $0.id == task }?.date
            facts["todo"] = ["text": .string(item.task.text), "completedAt": date.map { .int(Int($0)) } ?? .null, "othersCanComplete": .bool(todo.list.flags.contains(.othersCanComplete)), "mine": .bool(mine), "completed": .bool(item.checked)]
        }
        return facts
    }
}

extension ClientPages {
    func makeChecklist(_ send: @escaping (TelegramMediaTodo) -> Void) {
        showChecklist([:], title: "NewTodo.Title.Create", focus: "title") { NewTodoDraft.media($0).map(send) }
    }

    func editChecklist(_ message: Message, task: Int32? = nil) {
        guard let original = NewTodoDraft.original(message, append: false, taskId: task), let list = ClientTodo(message) else { return }
        showChecklist(["original": .record(original)], title: "NewTodo.Title.Edit", focus: list.items.firstIndex { $0.task.id == task }.map { "task.\($0 + 1)" } ?? "title")
    }

    func addTask(_ message: Message) {
        guard let original = NewTodoDraft.original(message, append: true), let list = ClientTodo(message) else { return }
        showChecklist(["original": .record(original)], title: "NewTodo.Title.AddTask", focus: "task.\(list.items.count + 1)")
    }

    private func showChecklist(_ state: [String: Value], title: String, focus: String, _ done: @escaping (Value) -> Void = { _ in }) {
        let made = make("poll.newtodo", state) { libraries in
            libraries.implementSource("account.isPremium") { _, _, emit in
                DispatchQueue.main.async { emit(false) }
                return {}
            }
            libraries.implementAction("ui.publish") { arguments, call in if arguments.first?.fields != nil { call.send("rewriteFinished", [.null]) } }
        }
        guard let made else { return }
        show(made, title: labels.text(title), button: "NewTodo.Action.Send", focus: [focus], size: CGSize(width: 340, height: 600), done)
    }
}

extension ClientMain {
    func openChecklist(_ message: Message, task: Int32? = nil, adds: Bool = false) {
        guard message.forwardInfo == nil else { return notice("Chat.Message.Todo.EditForwardedError") }
        guard adds else { return pages.editChecklist(message, task: task) }
        let _ = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else { return }
            guard peer?.isPremium != true else { return self.pages.addTask(message) }
            let text = self.labels.text("Chat.Service.Todo.Complete.Premium").replacingOccurrences(of: #"\s*\[[^\]]*\]\(\)\s*$"#, with: "", options: .regularExpression)
            self.app.ask(ClientDialog(text: text, single: true)) { _ in }
        })
    }

    func perform(_ action: String, task: ClientTodo.Item, _ message: Message, in history: ClientHistory) {
        switch action {
        case "todoToggle": self.history(history, toggle: task, in: message.id)
        case "todoCopy":
            _ = Screen.copy(task.task.text)
            app.toast(labels.text("Share.Link.Copied"))
        case "todoEdit": openChecklist(message, task: task.task.id)
        case "todoDelete":
            guard ClientTodo(message)?.items.count != 1 else { return perform("delete", message) }
            app.ask(ClientDialog(text: labels.text("Chat.Context.Todo.Delete.Confirm"))) { [weak self] in
                if $0 == "ok" { self?.pages.account.checklists.remove(task.task.id, from: message.id) }
            }
        default: break
        }
    }
}
