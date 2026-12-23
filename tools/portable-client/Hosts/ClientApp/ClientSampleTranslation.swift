import Postbox
import SwiftSignalKit
import TelegramCore

extension ClientSample {
    static let harbour = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(13)), title: "Hafenrunde", photo: [], participantCount: 4, role: .member, membership: .Member, flags: [],
                                       defaultBannedRights: nil, migrationReference: nil, creationDate: 1_700_000_000, version: 1)
    private static let question = (german: ["Welches Boot nehmen wir am Samstag?", "Das kleine Segelboot", "Die alte Fähre", "Wir gehen lieber zu Fuß"],
                                   english: ["Which boat do we take on Saturday?", "The small sailing boat", "The old ferry", "We would rather walk"])
    private static let talk: [(author: Int, german: String, english: String, bold: (german: String, english: String)?)] = [
        (0, "Guten Morgen! Der Nebel über dem Hafen ist heute besonders dicht.", "Good morning! The fog over the harbour is very thick today.", nil),
        (1, "Die erste Fähre fährt deshalb erst um zehn Uhr.", "That is why the first ferry only leaves at ten.", ("erst um zehn Uhr", "only leaves at ten")),
        (3, "Ich habe frische Brötchen für alle mitgebracht.", "I brought fresh rolls for everyone.", nil),
        (-1, "Thank you, I'll be there in a few minutes", "Thank you, I'll be there in a few minutes", nil),
        (0, "Wir treffen uns wie immer am roten Leuchtturm.", "As always, we meet at the red lighthouse.", nil),
        (1, "Das Wetter soll am Nachmittag deutlich besser werden.", "The weather should get much better in the afternoon.", nil),
        (3, "Vergesst bitte eure warmen Jacken nicht, auf dem Wasser ist es kalt.", "Please don't forget your warm jackets, it is cold on the water.", nil),
        (0, "Der Kapitän zeigt uns nachher noch den alten Maschinenraum.", "Later the captain will show us the old engine room.", nil),
        (-1, "Ich bringe die Kamera und eine Karte vom Hafen mit.", "I'll bring the camera and a map of the harbour.", nil),
        (1, "Danach gibt es in der kleinen Fischerei eine heiße Suppe.", "Afterwards there is hot soup at the small fishery.", nil),
        (3, "Wer möchte, kann abends noch mit ins Hafenmuseum kommen.", "Anyone who likes can join us at the harbour museum in the evening.", nil),
        (0, "", "", nil),
        (1, "Sehr gerne, das Museum wollte ich schon lange einmal sehen!", "I'd love to, I have wanted to see the museum for a long time!", nil),
    ]

    private static func mark(_ part: String?, in text: String) -> [MessageTextEntity] {
        guard let part, let range = text.range(of: part) else { return [] }
        let start = text.utf16.distance(from: text.startIndex, to: range.lowerBound)
        return [MessageTextEntity(range: start ..< start + part.utf16.count, type: .Bold)]
    }

    static func fillTranslation(_ transaction: Transaction, own: PeerId, people: [TelegramUser], now: Int32) {
        transaction.updatePeersInternal([harbour]) { $1 }
        transaction.updatePeerCachedData(peerIds: [harbour.id]) { _, _ -> CachedPeerData? in
            CachedGroupData().withUpdatedParticipants(CachedGroupParticipants(participants: [.creator(id: people[0].id, rank: nil)] + [people[1].id, people[3].id, own].map { .member(id: $0, invitedBy: people[0].id, invitedAt: now, rank: nil) }, version: 1))
        }
        let poll = poll(5, question.german[0], zip(question.german.dropFirst(), [4, 1, 2]).map { (text: $0, votes: $1) })
        let stored = talk.enumerated().map { index, line -> StoreMessage in
            var attributes: [MessageAttribute] = [TextEntitiesMessageAttribute(entities: mark(line.bold?.german, in: line.german))]
            if index == talk.count - 1 { attributes.append(ReplyMessageAttribute(messageId: MessageId(peerId: harbour.id, namespace: Namespaces.Message.Cloud, id: 11), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)) }
            return StoreMessage(id: MessageId(peerId: harbour.id, namespace: Namespaces.Message.Cloud, id: Int32(index + 1)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now - 1_000_000 + Int32(index) * 60,
                                flags: line.author < 0 ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: line.author < 0 ? own : people[line.author].id, text: line.german, attributes: attributes,
                                media: line.german.isEmpty ? [poll] : [])
        }
        keep(stored, in: harbour.id, last: Int32(stored.count), transaction)
    }

    static func translation(_ text: String) -> String? {
        if text.hasPrefix(question.german[0]) { return question.english[0] + "\n" + question.english.dropFirst().map { "\n🔘 " + $0 }.joined() }
        return talk.first { $0.german == text }?.english
    }

    static func translate(_ postbox: Postbox, _ ids: [MessageId], to language: String) -> Signal<Never, TranslationError> {
        postbox.transaction { transaction in
            for id in ids {
                transaction.updateMessage(id) { message in
                    let line = talk.first { $0.german == message.text }, isPoll = message.media.first is TelegramMediaPoll, text = isPoll ? question.english[0] : line?.english ?? message.text
                    let translation = TranslationMessageAttribute(text: text, entities: mark(line?.bold?.english, in: text), additional: isPoll ? question.english.dropFirst().map { .init(text: $0, entities: []) } : [], toLang: language)
                    return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags),
                                                tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: message.author?.id, text: message.text,
                                                attributes: message.attributes.filter { !($0 is TranslationMessageAttribute) } + [translation], media: message.media))
                }
            }
        } |> delay(0.4, queue: .mainQueue()) |> castError(TranslationError.self) |> ignoreValues
    }
}
