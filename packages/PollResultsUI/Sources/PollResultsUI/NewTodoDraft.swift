import InputDataUI
import LoomCore
import Postbox
import TelegramCore

enum NewTodoDraft {
    static func original(_ message: Message, append: Bool, taskId: Int32? = nil) -> LoomRecord? {
        guard let media = message.media.lazy.compactMap({ $0 as? TelegramMediaTodo }).first else { return nil }
        let tasks: [Value] = media.items.map { item in
            ["text": .string(item.text), "entities": LoomInputRichText.records(item.entities, associatedMedia: message.associatedMedia), "taskId": .int(Int(item.id))]
        }
        var draft: LoomRecord = [
            "peerId": .string(String(message.id.peerId.toInt64())), "id": .int(Int(message.id.id)),
            "title": .string(media.text), "titleEntities": LoomInputRichText.records(media.textEntities, associatedMedia: message.associatedMedia),
            "tasks": .list(tasks), "othersCanComplete": .bool(media.flags.contains(.othersCanComplete)),
            "othersCanAdd": .bool(media.flags.contains(.othersCanAppend))
        ]
        switch message.id.namespace {
        case Namespaces.Message.ScheduledCloud: draft["collection"] = "scheduled"
        case Namespaces.Message.QuickReplyCloud: draft["collection"] = "quickReply"
        default: draft["collection"] = "history"
        }
        draft["mode"] = append ? "append" : "edit"
        if !append { draft["focusedTaskId"] = taskId.map { .int(Int($0)) } ?? .null }
        return draft
    }

    static func media(_ value: Value) -> TelegramMediaTodo? {
        guard case let .record(fields) = value, let title = fields["title"]?.asString, let tasks = fields["tasks"]?.asList else { return nil }
        let items = tasks.enumerated().compactMap { index, task -> TelegramMediaTodo.Item? in
            guard case let .record(item) = task, let text = item["text"]?.asString else { return nil }
            return .init(text: text, entities: LoomInputRichText.messageEntities(text, item["entities"]), id: Int32(index + 1))
        }
        var flags: TelegramMediaTodo.Flags = []
        if fields["othersCanComplete"]?.isTruthy == true { flags.insert(.othersCanComplete) }
        if fields["othersCanAdd"]?.isTruthy == true { flags.insert(.othersCanAppend) }
        return TelegramMediaTodo(flags: flags, text: title, textEntities: LoomInputRichText.messageEntities(title, fields["titleEntities"]), items: items, completions: [])
    }
}
