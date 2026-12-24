import ChatModeTypes
import ChatPollRules
import ClientPlatform
import CurrencyFormat
import Foundation
import FoundationUtils
import Localization
import LoomCore
import PlatformServices
import Postbox
import Strings
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

final class ClientLabels {
    private let strings: Environment
    let account: PeerId
    let events: ClientEvents
    private let time = DateFormatter()
    private let weekday = DateFormatter()
    private let short = DateFormatter()
    private let day = DateFormatter()
    private let year = DateFormatter()
    private let grouped = NumberFormatter()

    init(_ strings: Environment, events: ClientEvents, account: PeerId, locale: Locale = SystemLanguage.current.locale) {
        self.strings = strings
        self.events = events
        self.account = account
        let order = DateFormatter.dateFormat(fromTemplate: "MdY", options: 0, locale: locale) ?? "", mark = [".", "/", "-"].first(where: order.contains) ?? "."
        let numeric = order.contains("M\(mark)d") ? "M\(mark)d\(mark)yy" : "d\(mark)MM\(mark)yy"
        for (formatter, format) in [(time, "HH:mm"), (weekday, "EEE"), (short, numeric)] {
            formatter.locale = locale
            formatter.dateFormat = format
        }
        for (formatter, template) in [(day, "MMMMd"), (year, "yMMMMd")] {
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate(template)
        }
        grouped.locale = locale
        grouped.numberStyle = .decimal
        Formatter.withSeparator.locale = locale
        Self.share(strings)
    }

    private static var isShared = false

    private static func share(_ strings: Environment) {
        guard !isShared else { return }
        isShared = true
        applyUILocalization(LocalizationSettings(primaryComponent: LocalizationComponent(
            languageCode: "en", localizedName: "English", localization: Localization(version: 0, entries: strings.strings.map { .string(key: $0, value: $1) }), customPluralizationCode: nil), secondaryComponent: nil))
    }

    static func useSystemTimeZone() {
        client_time_zone_prepare {
            NSTimeZone.resetSystemTimeZone()
            NSTimeZone.default = .current
            _ = TimeZone.current
        }
    }

    private func date(_ timestamp: Int32) -> Date { Date(timeIntervalSince1970: Double(timestamp)) }

    func text(_ key: String, _ arguments: String...) -> String {
        arguments.isEmpty ? strings.localized(key) : strings.formatted(key, arguments.map { .string($0) }) ?? strings.localized(key)
    }

    func text(_ key: String, _ number: Int) -> String { strings.formatted(key, [.int(number)]) ?? strings.localized(key) }

    func album(photos: Int, videos: Int) -> String {
        var parts: [String] = []
        if photos > 0 { parts.append(strings.formatted("PeerInfo.MediaList.Photos", [.int(photos)]) ?? text("Chat.List.Photo")) }
        if videos > 0 { parts.append(strings.formatted("PeerInfo.MediaList.Videos", [.int(videos)]) ?? text("Chat.List.Video")) }
        return parts.joined(separator: ", ")
    }

    private func counted(_ key: String, _ count: Int) -> String {
        (strings.formatted(key, [.int(count)]) ?? "").replacingOccurrences(of: String(count), with: grouped.string(from: NSNumber(value: count)) ?? String(count))
    }

    func votes(_ poll: ChatPollRules) -> String {
        let key = "Chat.\(poll.isQuiz ? "Quiz" : "Poll").TotalVotes"
        return poll.total > 0 ? counted(poll.isQuiz ? key : key + "1", poll.total) : text(key + (poll.poll.isClosed ? "ResultEmpty" : "Empty"))
    }

    func kind(_ poll: ChatPollRules) -> String {
        text("Chat.Poll.Type." + (poll.poll.isClosed ? "Closed" : (poll.poll.publicity == .public ? "" : "Anonymous") + (poll.isQuiz ? "Quiz" : poll.poll.publicity == .public ? "Public" : "")))
    }

    func clock(_ timestamp: Int32) -> String { time.string(from: date(timestamp)) }

    func brief(_ timestamp: Int32) -> String {
        let at = date(timestamp), calendar = Calendar.current
        if calendar.isDateInToday(at) { return time.string(from: at) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: at), to: calendar.startOfDay(for: Date())).day ?? 0
        return (days < 7 ? weekday : short).string(from: at)
    }

    func heading(_ timestamp: Int32) -> String {
        let at = date(timestamp)
        if Calendar.current.isDateInToday(at) { return text("Date.Today") }
        return (Calendar.current.isDate(at, equalTo: Date(), toGranularity: .year) ? day : year).string(from: at)
    }

    func planned(_ timestamp: Int32) -> String {
        if timestamp == scheduleWhenOnlineTimestamp { return text("Chat.Date.ScheduledUntilOnline") }
        return Calendar.current.isDateInToday(date(timestamp)) ? text("Chat.Date.ScheduledForToday") : text("Chat.Date.ScheduledFor", heading(timestamp))
    }

    func title(_ peer: Peer?) -> String {
        guard let peer else { return text("Peer.DeletedUser") }
        if peer.id == account { return text("Peer.SavedMessages") }
        return person(peer)
    }

    func isGroup(_ peer: Peer?) -> Bool {
        if let channel = peer as? TelegramChannel, case .group = channel.info { return true }
        return peer is TelegramGroup
    }

    func person(_ peer: Peer?) -> String { peer?.displayTitle ?? text("Peer.DeletedUser") }

    func sender(_ peer: Peer) -> String { peer.id == account ? text("ChatList.You") : person(peer) }

    func actor(_ peer: Peer?) -> String { peer?.id == account ? text("Chat.Service.You") : person(peer) }

    func service(_ message: Message) -> String? {
        guard let action = message.media.lazy.compactMap({ $0 as? TelegramMediaAction }).first?.action else { return nil }
        if case let .customText(words, _, _) = action { return words }
        return ((isPlain(action, message) ? told(action, message) : nil) ?? event(message))?.line
    }

    private func isPlain(_ action: TelegramMediaActionType, _ message: Message) -> Bool {
        switch action {
        case let .paymentSent(currency, _, _, _, _), let .paymentRefunded(_, currency, _, _, _): return currency != XTR && currency != "TON"
        case .pinnedMessageUpdated, .gameScore: return !message.associatedMessages.isEmpty
        case let .giveawayLaunched(stars): return stars == nil
        case .giftTon, .geoProximityReached, .setChatTheme(.gift): return false
        default: return true
        }
    }

    private func told(_ action: TelegramMediaActionType, _ message: Message) -> ClientEvent? {
        if case .starGift(.unique, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _) = action { return nil }
        let (words, entities, _) = serviceMessageText(message, accountPeerId: account)
        if words.isEmpty, case let .phoneCall(_, _, _, isVideo) = action { return ClientEvent(text("ChatList.Service.\(isVideo ? "VideoCall" : "Call").Cancelled")) }
        return words.isEmpty ? nil : ClientEvent(words, entities)
    }

    func event(_ message: Message) -> ClientEvent? {
        guard let action = message.media.lazy.compactMap({ $0 as? TelegramMediaAction }).first?.action else { return nil }
        if case .historyCleared = action { return ClientEvent("") }
        if case let .customText(words, _, _) = action { return ClientEvent(words) }
        var event = composed(action, message) ?? told(action, message) ?? ClientEvent(text("ChatList.UnsupportedMessage"))
        if !event.subject.isEmpty {
            let source = message.attributes.lazy.compactMap { $0 as? ReplyMessageAttribute }.first.flatMap { message.associatedMessages[$0.messageId]?.id }
            if let source { event.link(event.subject, to: ClientLink.message(source), options: .backwards) }
            if let author = message.author { event.link(person(author), to: ClientLink.person + String(author.id.toInt64())) }
        }
        return event
    }

    func media(_ message: Message) -> String? {
        for media in message.media {
            switch media {
            case is TelegramMediaWebpage, is TelegramMediaAction: continue
            case is TelegramMediaImage where message.containsSecretMedia: return text("ChatList.Service.DestructingPhoto")
            case let file as TelegramMediaFile where file.isVideo && message.containsSecretMedia: return text("ChatList.Service.DestructingVideo")
            case let expired as TelegramMediaExpiredContent:
                switch expired.data {
                case .image: return text("ServiceMessage.ExpiredPhoto")
                case .file: return text("ServiceMessage.ExpiredVideo")
                case .voiceMessage: return text("ServiceMessage.ExpiredVoiceMessage")
                case .videoMessage: return text("ServiceMessage.ExpiredVideoMessage")
                }
            case is TelegramMediaUnsupported: return text("ChatList.UnsupportedMessage")
            default:
                let name = pullText(from: message.withUpdatedText("").withUpdatedAttributes(message.attributes.filter { !($0 is TextEntitiesMessageAttribute || $0 is RichTextMessageAttribute) })).string as String
                return name.isEmpty ? text("ChatList.UnsupportedMessage") : name
            }
        }
        return nil
    }

    func preview(_ message: Message) -> String {
        if let service = service(message) { return service }
        if message.containsSecretMedia || message.media.contains(where: { $0 is TelegramMediaExpiredContent || $0 is TelegramMediaUnsupported }), let media = media(message) { return media }
        let shown = pullText(from: message).string as String
        return shown.isEmpty ? media(message) ?? text("ChatList.UnsupportedMessage") : shown
    }

    func veiled(_ message: Message) -> String { pullText(from: message).justSpoiled }

    func length(_ seconds: Int32) -> String {
        let hours = seconds / 3600, minutes = seconds / 60 % 60, remainder = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, remainder) : "\(minutes):" + (remainder < 10 ? "0" : "") + String(remainder)
    }

    func length(_ seconds: Double) -> String { length(Int32(min(max(0, seconds.rounded()), 359_999))) }

    func kind(_ peer: Peer?) -> String { peer is TelegramGroup ? "group" : isGroup(peer) ? "supergroup" : peer is TelegramChannel ? "channel" : "user" }

    func birthday(_ birthday: TelegramBirthday) -> String { (birthday.year == nil ? day : year).string(from: birthday.dateForPicker ?? Date()) }

    private static var now: Int32 { Int32(Date().timeIntervalSince1970) }

    func isOnline(_ view: PeerView) -> Bool {
        guard let peer = peerViewMainPeer(view), peer.id != account, let presence = view.peerPresences[peer.id] as? TelegramUserPresence else { return false }
        return userPresenceWords(presence, timeDifference: 0, relativeTo: Self.now).1
    }

    func presence(_ view: PeerView, _ peer: Peer) -> String {
        peer.id == account ? text("Peer.Status.online") : peerStatusWords(for: view, timeDifference: { 0 }).status
    }

    func status(_ view: PeerView) -> String { peerViewMainPeer(view).flatMap { $0.id == account ? nil : presence(view, $0) } ?? "" }

    func presence(_ presence: TelegramUserPresence?) -> String {
        presence.map { userPresenceWords($0, timeDifference: 0, relativeTo: Self.now).0 } ?? text("Peer.Status.longTimeAgo")
    }

    func seen(_ view: PeerView) -> String {
        guard let peer = peerViewMainPeer(view), peer.id != account, case .present? = (view.peerPresences[peer.id] as? TelegramUserPresence)?.status else { return "" }
        return isOnline(view) ? "online" : "offline"
    }

    func activity(_ active: [(Peer?, PeerInputActivity)], group: Bool) -> String {
        guard let (peer, first) = active.first(where: { Self.verb($0.1) != nil }), let verb = Self.verb(first) else { return "" }
        guard group else { return text("Peer.Activity.User." + verb) }
        if active.count == 2, let other = Self.verb(active[1].1), other != verb {
            return active.map { peer, _ in
                if let name = (peer as? TelegramUser)?.firstName, !name.isEmpty { return name }
                return person(peer)
            }.joined(separator: ", ")
        }
        let others = active.count - 1
        return others > 0 ? text("Peer.Activity.Chat.Multi.\(verb)1", person(peer), String(others)) : text("Peer.Activity.Chat." + verb, person(peer))
    }

    private static func verb(_ activity: PeerInputActivity) -> String? {
        switch activity {
        case .typingText: return "TypingText"
        case .uploadingFile: return "SendingFile"
        case .recordingVoice: return "RecordingAudio"
        case .uploadingPhoto: return "SendingPhoto"
        case .uploadingVideo, .uploadingInstantVideo: return "SendingVideo"
        case .playingGame: return "PlayingGame"
        case .recordingInstantVideo: return "RecordingVideo"
        case .choosingSticker: return "ChoosingSticker"
        case .speakingInGroupCall, .interactingWithEmoji, .seeingEmojiInteraction: return nil
        }
    }

    func veiled(_ text: String, _ entities: [MessageTextEntity]) -> String {
        entities.reduce(text) { $1.type == .Spoiler ? $0.spoiler(NSRange($1.range)) : $0 }
    }
}

extension TelegramPeerNotificationSettings {
    var isMuted: Bool {
        guard case let .muted(until) = muteState else { return false }
        return until > Int32(Date().timeIntervalSince1970)
    }
}
