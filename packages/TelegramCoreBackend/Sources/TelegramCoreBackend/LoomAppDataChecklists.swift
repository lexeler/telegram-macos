import LoomCore
import Postbox
import TelegramCore

enum ChecklistChange {
    case append([TelegramMediaTodo.Item])
    case replace(TelegramMediaTodo)

    init?(_ draft: LoomRecord, to original: TelegramMediaTodo, append: Bool, entities: (String, Value) -> [MessageTextEntity]) {
        guard let title = draft["title"]?.asString, let tasks = draft["tasks"]?.asList else { return nil }
        var used = Set(original.items.map(\.id)), next = max(0, used.max() ?? 0)
        let items = tasks.compactMap { task -> TelegramMediaTodo.Item? in
            guard case let .record(item) = task, let text = item["text"]?.asString else { return nil }
            let taskId: Int32
            if !append, let existing = item["taskId"]?.asInt.flatMap(Int32.init(exactly:)), used.contains(existing) { taskId = existing } else {
                repeat { next = next == .max ? 1 : next + 1 } while used.contains(next)
                taskId = next
                used.insert(next)
            }
            return TelegramMediaTodo.Item(text: text, entities: entities(text, item["entities"] ?? []), id: taskId)
        }
        guard items.count == tasks.count else { return nil }
        guard !append else {
            self = .append(items)
            return
        }
        var flags: TelegramMediaTodo.Flags = []
        if draft["othersCanComplete"]?.isTruthy == true { flags.insert(.othersCanComplete) }
        if draft["othersCanAdd"]?.isTruthy == true { flags.insert(.othersCanAppend) }
        self = .replace(TelegramMediaTodo(flags: flags, text: title, textEntities: entities(title, draft["titleEntities"] ?? []), items: items, completions: []))
    }
}
