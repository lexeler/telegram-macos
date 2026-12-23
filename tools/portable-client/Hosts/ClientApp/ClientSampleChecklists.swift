import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

extension ClientSample {
    static func checklists(own: Peer, people: [TelegramUser], after last: Int32, at time: Int32) -> [StoreMessage] {
        func message(_ index: Int32, _ author: Peer, _ title: String, _ flags: TelegramMediaTodo.Flags, _ tasks: [(text: String, by: Peer?)]) -> StoreMessage {
            let list = TelegramMediaTodo(flags: flags, text: title, textEntities: [], items: tasks.enumerated().map { .init(text: $1.text, entities: [], id: Int32($0 + 1)) },
                                         completions: tasks.enumerated().compactMap { index, task in task.by.map { .init(id: Int32(index + 1), date: time + 7200, completedBy: $0.id) } })
            return StoreMessage(id: MessageId(peerId: trip, namespace: Namespaces.Message.Cloud, id: last + index), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: time + index * 60, flags: author.id == own.id ? [] : [.Incoming], tags: [],
                                globalTags: [], localTags: [], forwardInfo: nil, authorId: author.id, text: "", attributes: [], media: [list])
        }
        return [message(1, people[0], "Before we leave", [.othersCanComplete, .othersCanAppend], [("Book the cabin", people[0]), ("Rent a kayak", nil), ("Check the weather", nil)]),
                message(2, own, "In my car", [], [("Tent", own), ("Firewood", nil)])]
    }

    static func change(_ postbox: Postbox, _ id: MessageId, _ change: ChecklistChange) {
        let _ = postbox.transaction { transaction in
            transaction.updateMessage(id) { message in
                guard let old = message.media.first as? TelegramMediaTodo else { return .skip }
                let new: TelegramMediaTodo
                switch change {
                case let .append(items): new = old.withUpdated(items: old.items + items)
                case let .replace(list): new = TelegramMediaTodo(flags: list.flags, text: list.text, textEntities: list.textEntities, items: list.items, completions: old.completions.filter { done in list.items.contains { $0.id == done.id } })
                }
                return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: message.tags,
                                            globalTags: message.globalTags, localTags: message.localTags, forwardInfo: nil, authorId: message.author?.id, text: message.text, attributes: message.attributes, media: [new]))
            }
        }.start()
    }
}

extension TelegramUser {
    var withPremium: TelegramUser {
        TelegramUser(id: id, accessHash: accessHash, firstName: firstName, lastName: lastName, username: username, phone: phone, photo: photo, botInfo: botInfo, restrictionInfo: restrictionInfo, flags: flags.union(.isPremium), emojiStatus: emojiStatus,
                     usernames: usernames, storiesHidden: storiesHidden, nameColor: nameColor, backgroundEmojiId: backgroundEmojiId, profileColor: profileColor, profileBackgroundEmojiId: profileBackgroundEmojiId, subscriberCount: subscriberCount, verificationIconFileId: verificationIconFileId)
    }
}
