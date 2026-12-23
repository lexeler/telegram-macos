import Postbox
import SwiftSignalKit
import TelegramCore

extension ClientSample {
    static let pinnedLines: Set<Int32> = [40, 120, 205]
    static let pinnedPhoto = "photo.png"

    private static func tag(_ postbox: Postbox, _ ids: [MessageId], isPinned: Bool) -> Signal<Never, UpdatePinnedMessageError> {
        postbox.transaction { transaction in
            for id in ids {
                var thread: Int64?
                transaction.updateMessage(id) { message in
                    thread = message.threadId
                    let tags = isPinned ? message.tags.union(.pinned) : message.tags.subtracting(.pinned)
                    return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags),
                                                tags: tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: message.author?.id, text: message.text,
                                                attributes: message.attributes, media: message.media))
                }
                for thread in Set([nil, thread]) { transaction.closeHistoryRange(peerId: id.peerId, threadId: thread, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1) }
            }
        } |> castError(UpdatePinnedMessageError.self) |> ignoreValues
    }

    static func pin(_ postbox: Postbox, _ update: PinnedMessageUpdate) -> Signal<Never, UpdatePinnedMessageError> {
        switch update {
        case let .pin(id, _, _): return tag(postbox, [id], isPinned: true)
        case let .clear(id): return tag(postbox, [id], isPinned: false)
        }
    }

    static func unpin(_ postbox: Postbox, _ ids: [MessageId]) -> Signal<Never, UpdatePinnedMessageError> { tag(postbox, ids, isPinned: false) }
}
