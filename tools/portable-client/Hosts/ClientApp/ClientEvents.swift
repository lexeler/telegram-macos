import ChatModeTypes
import CurrencyFormat
import Foundation
import LoomCompiler
import LoomCore
import PlatformServices
import Postbox
import TelegramCore
import TelegramUtils

final class ClientEvents {
    private let rows, calls, separators: LoomDocumentEvaluator
    private let separatorMetrics: Value
    private(set) lazy var callSizes = value(calls, "metrics", [:], slot: "layout")?.fields

    init(_ strings: Environment, folder: URL) throws {
        func document(_ id: String) throws -> Document {
            let file = folder.appendingPathComponent(id + ".loom")
            return try LoomCompiler.compile(String(contentsOf: file, encoding: .utf8), modules: LoomScreenBuild.moduleFiles(root: folder), sourceID: file.path)
        }
        func evaluator(_ id: String) throws -> LoomDocumentEvaluator {
            LoomDocumentEvaluator(id: id, document: try document(id), environment: { strings }, libraries: .standard, trust: .app, memoizePureResults: 256)
        }
        rows = try evaluator("chat.service.presentation")
        calls = try evaluator("chat.call.presentation")
        separators = try evaluator("chat.history.separator.layout")
        let metrics = try document("chat.history.metrics").meta
        separatorMetrics = .record(LoomRecord(Self.metrics.compactMapValues { metrics[$0] }))
    }

    func row(_ handler: String, _ facts: [String: Value]) -> Value? { value(rows, handler, facts) }
    func call(_ facts: [String: Value]) -> [String: Value]? { value(calls, "present", facts, slot: "plan")?.fields }

    func separatorSize(width: CGFloat) -> [String: Value]? {
        separators.value("separatorSize", [.double(Double(width)), false, true, separatorMetrics], slot: "layout")?.fields
    }

    func topic(_ row: [String: Value]) -> [String: Value]? {
        separators.value("topic", [.record(LoomRecord(row)), separatorMetrics], slot: "layout")?.fields
    }

    private static let metrics = [
        "forumHeight": "forumTopicPillHeight", "forumPadding": "forumTopicVerticalPadding", "peerHeight": "peerTopicPillHeight", "peerPadding": "peerTopicVerticalPadding", "dateHeight": "dateRowHeight", "dateInset": "datePillMaximumWidthInset",
        "topicInset": "topicTitleWidthInset", "iconSize": "topicIconSize", "iconOffset": "topicIconOffset", "titleGap": "topicTitleGap", "chevronGap": "topicChevronGap", "chevronRise": "topicChevronRise", "lineHeight": "topicLineHeight",
        "verticalOffset": "serviceVerticalTopicOffset",
    ]

    private func value(_ evaluator: LoomDocumentEvaluator, _ handler: String, _ facts: [String: Value], slot: String = "output") -> Value? {
        evaluator.value(handler, facts.isEmpty ? [] : [.record(LoomRecord(facts))], slot: slot)
    }
}

struct ClientEvent {
    let text: String
    var icon: Int64?
    private(set) var subject = ""
    private(set) var links: [(words: Range<String.Index>, target: String)] = []

    init(_ text: String) { self.text = text }

    init(_ words: String, _ entities: [MessageTextEntity]) {
        var text = words
        for case let (.CustomEmoji(_, id), range) in entities.map({ ($0.type, Range(NSRange($0.range), in: words)) }) {
            guard let range else { continue }
            icon = id
            text = words.replacingCharacters(in: range, with: ClientRun.object)
        }
        self.text = text.replacingOccurrences(of: "**", with: "")
    }

    init?(_ value: Value?) {
        guard var text = value?.asString ?? value?.fields?["text"]?.asString, !text.isEmpty else { return nil }
        if let fields = value?.fields {
            let place = fields["valuesStart"]?.asInt.flatMap { start in fields["valuesLength"]?.asInt.flatMap { Range(NSRange(location: start, length: $0), in: text) } }
            subject = (fields["snippet"]?.asString ?? fields["option"]?.asString ?? place.map { String(text[$0]) } ?? "").replacingOccurrences(of: "**", with: "")
        }
        if let icon = value?.fields?["icon"]?.asString.flatMap(Int64.init) {
            self.icon = icon
            text = text.replacingOccurrences(of: "~~\(icon)~~", with: ClientRun.object)
        }
        self.text = text.replacingOccurrences(of: "**", with: "")
    }

    var runs: [Value]? {
        guard let icon else { return nil }
        let marker: Value = ["text": "🤡", "emoji": .string(String(icon))]
        return Array(text.components(separatedBy: ClientRun.object).flatMap { [["text": .string($0)], marker] }.dropLast())
    }

    var line: String { text.replacingOccurrences(of: ClientRun.object, with: "").trimmingCharacters(in: .whitespaces) }

    mutating func link(_ words: String, to target: String, options: String.CompareOptions = []) {
        if let place = text.range(of: words, options: options) { links.append((place, target)) }
    }
}

extension ClientLabels {
    private func optional(_ text: String?) -> Value { text.map(Value.string) ?? .null }

    private func money(_ amount: Int64, _ currency: String) -> String {
        switch currency {
        case TON: return formatTonAmountText(amount) + " TON"
        case XTR: return text("Star.List.Item.Count", Int(amount))
        default: return formatCurrencyAmount(amount, currency: currency)
        }
    }

    func composed(_ action: TelegramMediaActionType, _ message: Message) -> ClientEvent? {
        let peer = message.peers[message.id.peerId], channel = !isGroup(peer) && peer is TelegramChannel
        let replied = message.attributes.lazy.compactMap { $0 as? ReplyMessageAttribute }.first.flatMap { message.associatedMessages[$0.messageId] }
        let common: [String: Value] = ["author": .string(actor(message.author)), "byAccount": .bool(message.author?.id == account), "peer": .string(person(peer)), "channel": .bool(channel)]
        func shared(_ handler: String, _ facts: [String: Value] = [:]) -> ClientEvent? { ClientEvent(events.row(handler, common.merging(facts) { $1 })) }
        func known(_ id: PeerId?) -> Value { optional(id.flatMap { message.peers[$0] }.map(person)) }
        func number(_ value: Int64?) -> Value { value.map { .int(Int($0)) } ?? .null }
        func members(_ ids: [PeerId], adding: Bool) -> ClientEvent? {
            let list = ids.map { ["id": .string(String($0.toInt64())), "available": true] as Value }, author = message.author.map { Value.string(String($0.id.toInt64())) } ?? .null
            return shared("memberChange", ["adding": .bool(adding), "authorId": author, "members": .list(list)]).map { ClientEvent($0.text + (ids.first == message.author?.id ? "" : ids.map { person(message.peers[$0]) }.joined(separator: ", "))) }
        }
        func tasks(_ items: [TelegramMediaTodo.Item]) -> Value {
            .list(items.enumerated().map { ["index": .int($0), "id": .int(Int($1.id)), "text": .string($1.text)] })
        }

        switch action {
        case let .groupCreated(title): return shared("groupCreated", ["title": .string(title)])
        case let .titleUpdated(title): return shared("title", ["title": .string(title)])
        case let .photoUpdated(image): return shared("photo", ["hasImage": .bool(image != nil), "hasVideo": .bool(image?.videoRepresentations.isEmpty == false)])
        case .channelMigratedFromGroup, .groupMigratedToChannel: return ClientEvent(events.row("migrated", [:]))
        case .historyScreenshot: return shared("screenshot")
        case let .messageAutoremoveTimeoutUpdated(period, source):
            return shared("timer", ["hasAuthor": .bool(message.author != nil), "group": .bool(isGroup(peer)), "seconds": .int(Int(period)), "global": .bool(source != nil && source == message.author?.id)])
        case .pinnedMessageUpdated: return shared("pinned", ["text": .string(replied.map(preview) ?? text("Messages.DeletedMessage")), "restricted": .null])
        case let .geoProximityReached(from, to, distance):
            return shared("proximity", ["from": .string(person(message.peers[from])), "to": .string(person(message.peers[to])), "fromAccount": .bool(from == account), "toAccount": .bool(to == account),
                                        "distance": .string(Platform.current.distanceString(meters: Double(distance)))])
        case let .setChatTheme(.emoticon(emoji)): return shared("theme", ["emoji": .string(emoji), "emojiToken": .string(emoji), "authorToken": .string(actor(message.author))])
        case let .setChatTheme(.gift(gift, _)):
            guard case let .unique(gift) = gift else { return nil }
            return shared("giftTheme", ["incoming": .bool(message.author?.id != account), "title": .string(gift.title), "number": .int(Int(gift.number))])
        case let .suggestedProfilePhoto(image): return shared("suggestedPhoto", ["hasImage": .bool(image != nil)])
        case let .setChatWallpaper(_, forBoth): return shared("wallpaper", ["same": false, "forBoth": .bool(forBoth)])
        case .setSameChatWallpaper: return shared("wallpaper", ["same": true, "forBoth": false])
        case let .copyProtectionToggle(_, disabled): return shared("copyProtection", ["disabled": .bool(disabled)])
        case let .copyProtectionRequest(expired, _, _):
            return shared("copyRequest", ["expired": .bool(expired), "period": 86_400, "timestamp": .int(Int(message.timestamp)), "now": .int(Int(Date().timeIntervalSince1970))])
        case let .addedMembers(ids): return members(ids, adding: true)
        case let .removedMembers(ids): return members(ids, adding: false)
        case .joinedByLink: return shared("memberNotice", ["kind": "joinedByLink"])
        case .peerJoined: return shared("memberNotice", ["kind": "joinedTelegram"])
        case .joinedByRequest: return shared("memberNotice", ["kind": "joinedByRequest"])
        case .joinedChannel: return shared("joinedChannel", ["recommended": 0, "hidden": true])
        case let .communityChanged(id): return shared("communityChanged", ["title": optional(id.flatMap { message.peers[$0] as? TelegramCommunity }?.title), "linked": .bool(id != nil), "bot": .bool((peer as? TelegramUser)?.botInfo != nil)])
        case .joinedViaCommunity: return shared("joinedViaCommunity")
        case let .groupCreatorChange(change): return shared("creatorChanged", ["pending": .bool(change.kind == .pending), "target": .string(person(message.peers[change.targetPeerId]))])

        case let .botDomainAccessGranted(domain): return shared("botNotice", ["kind": "domain", "value": .string(domain)])
        case let .botAppAccessGranted(name, _): return shared("botNotice", ["kind": "app", "value": optional(name)])
        case let .webViewData(button): return shared("botNotice", ["kind": "webData", "value": .string(button)])
        case .attachMenuBotAllowed: return shared("botNotice", ["kind": "writeAccess"])
        case let .gameScore(_, score):
            let game = replied?.media.lazy.compactMap { $0 as? TelegramMediaGame }.first
            return shared("gameScore", ["score": .int(Int(score)), "game": .string(game?.name ?? text("Messages.DeletedMessage"))]).map { ClientEvent(actor(message.author) + " " + $0.line) }
        case let .botSentSecureValues(types): return shared("secureValues", ["types": .list(types.map { .int(Int($0.rawValue)) })])
        case let .requestedPeer(_, ids): return shared("requestedPeer", ["bot": .string(person(peer)), "names": .list(ids.map { .string(person(message.peers[$0])) })])
        case let .botInvite(inviter): return shared("botInvitation", ["inviter": known(inviter), "forBot": .bool((peer as? TelegramUser)?.botInfo != nil)])
        case let .managedBotCreated(bot): return shared("managedBot", ["bot": .string(person(message.peers[bot]))])
        case let .topicCreated(title, _, icon): return shared("topic", ["created": true, "title": .string(title), "icon": optional(icon.map { String($0) })])
        case let .topicEdited(components):
            let changes = components.map { component -> Value in
                switch component {
                case let .title(title): return ["kind": "title", "value": .string(title)]
                case let .iconFileId(icon): return ["kind": "icon", "value": optional(icon.map { String($0) })]
                case let .isClosed(closed): return ["kind": "closed", "value": .bool(closed)]
                case let .isHidden(hidden): return ["kind": "hidden", "value": .bool(hidden)]
                }
            }
            return changes.isEmpty ? nil : shared("topic", ["created": false, "changes": .list(changes)])
        case let .todoCompletions(completed, incompleted):
            guard let list = replied?.media.lazy.compactMap({ $0 as? TelegramMediaTodo }).first else { return nil }
            return shared("todo", ["append": false, "completed": .list(completed.map { .int(Int($0)) }), "incompleted": .list(incompleted.map { .int(Int($0)) }), "items": tasks(list.items)])
        case let .todoAppendTasks(items):
            let list = replied?.media.lazy.compactMap { $0 as? TelegramMediaTodo }.first
            return shared("todo", ["append": true, "completed": [], "incompleted": [], "title": .string(list?.text ?? text("Messages.DeletedMessage")), "items": tasks(items)])
        case let .pollOptionAppended(option): return shared("pollOption", ["added": true, "option": .string(option.text)])
        case let .pollOptionDeleted(option): return shared("pollOption", ["added": false, "option": .string(option.text)])

        case let .paymentSent(currency, amount, _, isRecurringInit, isRecurringUsed):
            let invoice = replied?.media.lazy.compactMap { $0 as? TelegramMediaInvoice }.first
            return shared("paymentSent", ["amount": .string(money(amount, currency)), "currency": .string(currency), "invoicePeer": known(replied?.id.peerId), "hasInvoice": .bool(invoice != nil), "title": optional(invoice?.title),
                                          "recurringInit": .bool(isRecurringInit), "recurringUsed": .bool(isRecurringUsed)])
        case let .paymentRefunded(_, currency, amount, _, _): return shared("refund", ["marker": "", "amount": .string(money(amount, currency))])
        case let .giftPremium(currency, amount, days, _, _, note, _):
            return shared("premiumGift", ["days": .int(Int(days)), "currency": .string(currency), "stars": .int(Int(amount)), "amount": .string(money(amount, currency)), "note": optional(note)])
        case let .giftStars(currency, amount, count, _, _, _):
            return shared("currencyGift", ["kind": "stars", "stars": .int(Int(count)), "amount": .string(money(amount, currency)), "servicePeer": .bool(message.author?.id.isTelegramNotifications == true)])
        case let .giftTon(currency, amount, _, _, _):
            return shared("currencyGift", ["kind": "ton", "amount": .string(money(amount, currency)), "servicePeer": .bool(message.author?.id.isTelegramNotifications == true)])
        case let .giveawayLaunched(stars): return shared("giveawayStarted", ["stars": number(stars)])
        case let .giveawayResults(winners, unclaimed, stars): return shared("giveawayResults", ["winners": .int(Int(winners)), "unclaimed": .int(Int(unclaimed)), "stars": .bool(stars)])
        case let .boostsApplied(boosts): return shared("boostsApplied", ["count": .int(Int(boosts)), "sender": .string(actor(message.author))])
        case let .paidMessagesRefunded(_, stars): return shared("paidMessage", ["stars": .int(Int(stars)), "refund": true])
        case let .paidMessagesPriceEdited(stars, _): return shared("paidMessage", ["stars": .int(Int(stars)), "refund": false])
        case .noPaidMessagesTokenUsed: return shared("noPaidMessages")
        case let .suggestedPostSuccess(amount): return shared("suggestedPostSuccess", ["channel": .string(person(peer)), "amount": .string(amount.fullyFormatted)])
        case let .suggestedPostRefund(refund):
            let chat = peer as? TelegramChannel, linked = chat?.linkedMonoforumId.flatMap { message.peers[$0] as? TelegramChannel }
            return shared("suggestedPostRefund", ["userInitiated": .bool(refund.isUserInitiated), "monoforum": .bool(chat?.isMonoForum == true), "canManageLinked": .bool(linked?.hasPermission(.manageDirect) == true)])

        case let .walletTonConnectRequest(flags, _, _, _, _, dapp): return shared("walletRequest", ["flags": .int(Int(flags)), "dapp": optional(dapp)])
        case let .gramTransfer(amount, _, _, comment, _, provider):
            return shared("gramTransfer", ["amount": .string(formatGramsText(amount, maxDecimalPositions: 3)), "incoming": .bool(message.author?.id != account), "unknown": .bool(message.id.peerId.isTelegramNotifications), "provider": optional(provider), "comment": optional(comment)])
        default: return nil
        }
    }
}
