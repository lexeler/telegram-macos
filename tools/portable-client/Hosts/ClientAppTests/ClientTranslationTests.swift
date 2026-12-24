@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientTranslationTests: XCTestCase {
    private let german = "Guten Morgen! Der Nebel über dem Hafen ist heute besonders dicht."
    private let english = "Good morning! The fog over the harbour is very thick today."

    private func harbour() throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.settle("chats") { !sample.chats.isEmpty }
        sample.app.main?.open(ClientSample.harbour.id)
        try sample.settle("translation bar") { sample.app.screens["translation"]?.value("width").asDouble ?? 0 > 0 && self.bar(sample) == "Translate to English" }
        return sample
    }

    private func bar(_ sample: SampleApp) -> String? {
        guard sample.app.window?.value("translation") == .bool(true) else { return nil }
        var text = ""
        sample.app.screens["translation"]?.root.forEachDescendant { if $0.style.id == "translate" { text = $0.style.accessibilityLabel } }
        return text
    }

    private func press(_ sample: SampleApp, _ event: String) { _ = sample.app.screens["translation"]?.emitted?(event, [""]) }

    private func message(_ sample: SampleApp, _ text: String) throws -> Message {
        var found: Message?
        for id in 1 ... 13 {
            if let message = sample.history?.message(MessageId(peerId: ClientSample.harbour.id, namespace: Namespaces.Message.Cloud, id: Int32(id))), message.text == text { found = message }
        }
        return try XCTUnwrap(found)
    }

    private func shown(_ sample: SampleApp) -> [String] {
        (1 ... 13).compactMap { id in
            guard let history = sample.history, let message = history.message(MessageId(peerId: history.peerId, namespace: Namespaces.Message.Cloud, id: Int32(id))) else { return nil }
            return history.translated.shown(message).text
        }
    }

    func testTheBarTranslatesTheChatAndBringsTheOriginalBack() throws {
        let sample = try harbour(), original = shown(sample)
        XCTAssertEqual(original.first, german)
        press(sample, "toggleTranslation")
        try sample.settle("translated rows") { self.shown(sample).first == self.english }
        XCTAssertEqual(bar(sample), "Show Original (German)")
        try sample.settle("every translation") { !self.shown(sample).contains { original.contains($0) && !$0.isEmpty && $0 != "Thank you, I'll be there in a few minutes" } }
        let rows = shown(sample)
        XCTAssertEqual(rows[3], "Thank you, I'll be there in a few minutes")
        XCTAssertEqual(rows[8], "I'll bring the camera and a map of the harbour.")
        XCTAssertNil(try message(sample, original[3]).translationAttribute(toLang: "en"))

        press(sample, "toggleTranslation")
        try sample.settle("original rows") { self.shown(sample) == original && self.bar(sample) == "Translate to English" }
    }

    func testAClickOnTheBarChangesTheTextInTheRows() throws {
        let sample = try harbour()
        func drawn() -> [String] {
            var texts: [String] = []
            sample.app.screens["history"]?.root.forEachDescendant { element in
                if let spans = element.style.spans.asList { texts.append(spans.compactMap { $0.fields?["text"]?.asString }.joined().replacingOccurrences(of: "\n", with: "")) }
            }
            return texts
        }
        try sample.settle("German rows") { drawn().contains(self.german) && !drawn().contains(self.english) }
        try sample.tap("translate")
        try sample.settle("English rows") { drawn().contains(self.english) && !drawn().contains(self.german) }
        try sample.tap("translate")
        try sample.settle("German rows again") { drawn().contains(self.german) && !drawn().contains(self.english) }
    }

    func testFormattingRepliesAndPollsAreTranslated() throws {
        let sample = try harbour()
        press(sample, "toggleTranslation")
        let history = try XCTUnwrap(sample.history)
        func shown(_ id: Int32) throws -> Message { try XCTUnwrap(history.message(MessageId(peerId: history.peerId, namespace: Namespaces.Message.Cloud, id: id)).map(history.translated.shown)) }
        try sample.settle("translated poll") { ((try? shown(12))?.media.first as? TelegramMediaPoll)?.text == "Which boat do we take on Saturday?" }

        let bold = try shown(2), entity = try XCTUnwrap(bold.textEntitiesAttribute?.entities.first)
        XCTAssertEqual((bold.text as NSString).substring(with: NSRange(location: entity.range.lowerBound, length: entity.range.count)), "only leaves at ten")
        XCTAssertEqual(bold.attributes.filter { $0 is TextEntitiesMessageAttribute }.count, 1)

        let original = try XCTUnwrap(history.message(MessageId(peerId: history.peerId, namespace: Namespaces.Message.Cloud, id: 12))?.media.first as? TelegramMediaPoll)
        let poll = try XCTUnwrap(try shown(12).media.first as? TelegramMediaPoll)
        XCTAssertEqual(original.text, "Welches Boot nehmen wir am Samstag?")
        XCTAssertEqual(poll.options.map(\.text), ["The small sailing boat", "The old ferry", "We would rather walk"])
        XCTAssertEqual(poll.options.map(\.opaqueIdentifier), original.options.map(\.opaqueIdentifier))

        let reply = try shown(13), id = try XCTUnwrap(reply.attributes.lazy.compactMap { $0 as? ReplyMessageAttribute }.first?.messageId)
        XCTAssertEqual(reply.associatedMessages[id]?.text, "Anyone who likes can join us at the harbour museum in the evening.")
    }

    func testTheMessageMenuOffersTranslateOnlyForOtherLanguages() throws {
        let sample = try harbour(), main = try XCTUnwrap(sample.app.main), history = try XCTUnwrap(sample.history)
        func titles(_ message: Message) throws -> [String] {
            main.history(history, menu: message, asGroup: false)
            var titles: [String] = []
            try sample.settle("menu") {
                titles = sample.app.window?.value("menu").asList?.compactMap { $0.fields?["title"]?.asString } ?? []
                return !titles.isEmpty
            }
            _ = sample.app.window?.emitted?("menuClosed", [])
            return titles
        }
        let foreign = try message(sample, german), own = try message(sample, "Thank you, I'll be there in a few minutes"), poll = try XCTUnwrap(history.message(MessageId(peerId: history.peerId, namespace: Namespaces.Message.Cloud, id: 12)))
        XCTAssertTrue(try titles(foreign).contains("Translate"))
        XCTAssertTrue(try titles(poll).contains("Translate"))
        XCTAssertFalse(try titles(own).contains("Translate"))
        main.pages.account.preferences.toggleTranslation()
        try sample.settle("no bar") { self.bar(sample) == nil }
        XCTAssertTrue(try titles(foreign).contains("Translate"))
        main.pages.account.preferences.toggleTranslation()
        try sample.settle("bar") { self.bar(sample) != nil }

        press(sample, "toggleTranslation")
        try sample.settle("translated rows") { self.shown(sample).first == self.english }
        XCTAssertFalse(try titles(try message(sample, german)).contains("Translate"))

        XCTAssertTrue(main.translation.perform("ignore"))
        try sample.settle("ignored language") { self.bar(sample) == nil }
        XCTAssertEqual(main.pages.account.preferences.snapshot.ignoredCodes, ["de"])
        XCTAssertEqual(shown(sample).first, german)
        XCTAssertFalse(try titles(foreign).contains("Translate"))
    }

    func testTheWindowTranslatesOneMessageAndTheWholeChat() throws {
        let sample = try harbour(), main = try XCTUnwrap(sample.app.main)
        main.translation.open(try message(sample, german))
        func value(_ name: String) -> Value { sample.app.screens["modal"]?.value("data").fields?[name] ?? .null }
        try sample.settle("translated text") { value("translated") == .string(self.english) }
        XCTAssertEqual(sample.sheet, "Translate")
        XCTAssertEqual(value("fromCode"), "de")
        XCTAssertEqual(value("toCode"), "en")
        XCTAssertEqual(value("canCopy"), true)
        XCTAssertEqual(sample.app.window?.value("modal").fields?["button"], "OK")
        try sample.settle("window as tall as its text") { 200 ... 500 ~= sample.app.window?.value("modal").fields?["height"]?.asInt ?? 0 }
        XCTAssertEqual(shown(sample).first, german)

        try sample.tap("translate_chat")
        try sample.settle("closed window") { sample.sheet.isEmpty }
        try sample.settle("translated rows") { self.shown(sample).first == self.english }
    }

    func testHidingTheBarIsUndoneInTheProfile() throws {
        let sample = try harbour(), main = try XCTUnwrap(sample.app.main)
        let titles = main.translation.items(header: false).compactMap { $0.fields?["title"]?.asString }
        XCTAssertEqual(titles, ["Choose Another Language", "Tone", "Do Not Translate German", "Hide"])
        XCTAssertTrue(main.translation.perform("hide"))
        try sample.settle("hidden bar") { self.bar(sample) == nil && sample.app.window?.value("toast").asString?.hasPrefix("Translation bar hidden.") == true }
        XCTAssertEqual(main.translation.items(header: true), [])

        main.pages.profile(ClientSample.harbour.id)
        try sample.tap("translate")
        try sample.settle("translated rows") { sample.page == nil && self.bar(sample) == "Show Original (German)" && self.shown(sample).first == self.english }
    }

    func testTheChatMenuChoosesLanguageAndTone() throws {
        let sample = try harbour(), main = try XCTUnwrap(sample.app.main)
        _ = sample.app.window?.emitted?("chatMenu", [])
        try sample.settle("menu") { sample.app.window?.value("menu") != .null }
        XCTAssertEqual(sample.app.window?.value("menu").asList?.first?.fields?["title"], "Translate")
        _ = sample.app.window?.emitted?("menuClosed", [])
        XCTAssertTrue(main.translation.perform(["tone", "formal"]))
        try sample.settle("formal tone") { main.translation.state.tone == .formal }
        XCTAssertTrue(main.translation.perform(["language", "fr"]))
        try sample.settle("French") { main.translation.state.to == "fr" && main.translation.state.tone == .formal && main.translation.state.translate }
        XCTAssertFalse(main.translation.perform("leave"))
    }

    private struct Chat {
        let live: ChatLiveTranslateContext
        let requests: Atomic<[(ids: [MessageId], language: String)]>
        let state: Atomic<ChatLiveTranslateContext.State>
        let watching: Disposable
    }

    private func chat(_ sample: SampleApp, _ id: PeerId, premium: Bool, paywall: BaseApplicationSettings.TranslatePaywall? = nil, answer: Signal<Never, TranslationError> = .never()) -> Chat {
        let account = sample.account, requests = Atomic<[(ids: [MessageId], language: String)]>(value: [])
        let settings = BaseApplicationSettings.defaultSettings.withUpdatedPaywall(paywall)
        let live = ChatLiveTranslateContext(peerId: id, environment: ChatTranslationEnvironment(account: account, engine: TelegramEngine(account: account), settings: .single(settings), language: .single("en"), baseLanguage: { "en" },
                                            isAvailable: { true }, isPremium: { _ in premium }, translate: { ids, language, _ in
                                                _ = requests.modify { $0 + [(ids, language)] }
                                                return answer
                                            }, countPaywall: {}, summaryFailed: { _ in }))
        let state = Atomic<ChatLiveTranslateContext.State>(value: .default)
        return Chat(live: live, requests: requests, state: state, watching: live.state.start(next: { _ = state.swap($0) }))
    }

    private func channel(_ sample: SampleApp, translates: Bool) -> PeerId {
        let old = SamplePeers.channel(77, nil, broadcast: true), now = Int32(Date().timeIntervalSince1970), text = german
        let made = TelegramChannel(id: old.id, accessHash: .personal(77), title: "Hafen", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: old.info, flags: translates ? [.autoTranslateEnabled] : [], restrictionInfo: nil,
                                   adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                                   approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        XCTAssertNotNil(first(sample.account.postbox.transaction { transaction -> Bool in
            transaction.updatePeersInternal([made]) { $1 }
            transaction.updatePeerCachedData(peerIds: [made.id]) { _, _ in CachedChannelData() }
            ClientSample.keep((1 ... 45).map { index in
                StoreMessage(id: MessageId(peerId: made.id, namespace: Namespaces.Message.Cloud, id: Int32(index)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now - 5000 + Int32(index), flags: [.Incoming], tags: [],
                             globalTags: [], localTags: [], forwardInfo: nil, authorId: made.id, text: text + " \(index)", attributes: [], media: [])
            }, in: made.id, last: 45, transaction)
            return true
        }))
        return made.id
    }

    private func messages(_ sample: SampleApp, _ id: PeerId) -> [Message] {
        first(sample.account.postbox.transaction { transaction in (1 ... 45).compactMap { transaction.getMessage(MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: $0)) } }) ?? []
    }

    func testOnlyAnAutotranslatedChannelIsTranslatedWithoutPremium() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let id = channel(sample, translates: false), plain = chat(sample, id, premium: false)
        try sample.settle("bar without Premium") { plain.state.with { $0.canTranslate && $0.paywall } }
        plain.live.translate(toLang: "en")
        plain.live.translate(messages(sample, id))
        sample.draw(20)
        XCTAssertFalse(plain.state.with(\.translate))
        XCTAssertEqual(plain.requests.with(\.count), 0)

        let counted = chat(sample, id, premium: false, paywall: .initialize())
        sample.draw(20)
        XCTAssertFalse(counted.state.with(\.canTranslate))

        let other = try SampleApp(self, opensSettings: false)
        let automatic = channel(other, translates: true), free = chat(other, automatic, premium: false)
        try other.settle("automatic translation") { free.state.with { $0.canTranslate && $0.translate && $0.autotranslate } }
        free.live.translate(messages(other, automatic))
        try other.settle("requests") { free.requests.with { $0.reduce(0) { $0 + $1.ids.count } } == 45 }
        XCTAssertEqual(free.requests.with { $0.map(\.ids.count) }, [20, 20, 5])
        XCTAssertEqual(Set(free.requests.with { $0.flatMap(\.ids) }).count, 45)
        XCTAssertEqual(free.requests.with { Set($0.map(\.language)) }, ["en"])
    }

    func testARefusedRequestLeavesTheOriginalAndIsNotRepeated() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let id = channel(sample, translates: false), refused = chat(sample, id, premium: true, answer: .fail(.limitExceeded) |> delay(0.1, queue: .mainQueue()))
        try sample.settle("bar") { refused.state.with(\.canTranslate) }
        refused.live.toggleTranslate()
        try sample.settle("translation") { refused.state.with(\.translate) }
        let latest = Array(messages(sample, id).suffix(5)), translated = ClientTranslated(sample.account.peerId)
        refused.live.translate(latest)
        try sample.settle("request") { refused.requests.with(\.count) == 1 }
        try sample.settle("answer") { refused.state.with(\.result).isEmpty }
        refused.live.translate(latest)
        sample.draw(20)
        XCTAssertEqual(refused.requests.with(\.count), 1)
        translated.update(refused.state.with { $0 })
        XCTAssertEqual(latest.map { translated.shown($0).text }, latest.map(\.text))
        XCTAssertFalse(latest.contains(where: translated.isLoading))
    }

    func testAnotherChatOpenedDuringTheRequestStaysAsItIs() throws {
        let sample = try harbour(), main = try XCTUnwrap(sample.app.main), history = try XCTUnwrap(sample.history)
        press(sample, "toggleTranslation")
        try sample.settle("request") { history.message(MessageId(peerId: history.peerId, namespace: Namespaces.Message.Cloud, id: 1)).map(history.translated.isLoading) == true }
        let mira = SamplePeers.id(2)
        main.open(mira)
        try sample.settle("other chat") { sample.history?.peerId == mira && sample.history?.count ?? 0 > 0 }
        sample.draw(80)
        XCTAssertNil(bar(sample))
        XCTAssertFalse(try XCTUnwrap(sample.history).translated.isActive)
        XCTAssertFalse(main.translation.state.canTranslate)

        main.open(ClientSample.harbour.id)
        try sample.settle("translated rows") { self.bar(sample) == "Show Original (German)" && self.shown(sample).first == self.english }
    }

    func testSavedAndScheduledMessagesHaveNoBarAndSecretChatsAreNeverSentAway() throws {
        let sample = try harbour(), main = try XCTUnwrap(sample.app.main)
        func message(in peer: PeerId) -> Message {
            Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [.Incoming], tags: [], globalTags: [],
                    localTags: [], customTags: [], forwardInfo: nil, author: nil, text: german, attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                    associatedThreadInfo: nil, associatedStories: [:])
        }
        XCTAssertEqual(main.translation.facts(message(in: sample.account.peerId))["translations"]?.fields?["message"]?.fields?["lang"], "de")
        let secret = message(in: SamplePeers.id(5, Namespaces.Peer.SecretChat))
        XCTAssertTrue(main.translation.facts(secret).isEmpty)
        main.translation.open(secret)
        sample.draw(5)
        XCTAssertNil(sample.app.screens["modal"])

        _ = sample.app.window?.emitted?("scheduledOpened", [])
        try sample.settle("scheduled messages") { sample.history?.isScheduled == true && self.bar(sample) == nil }
        _ = sample.app.window?.emitted?("scheduledClosed", [])
        try sample.settle("bar") { self.bar(sample) == "Translate to English" }

        main.open(sample.account.peerId)
        try sample.settle("Saved Messages") { sample.history?.peerId == sample.account.peerId && self.bar(sample) == nil }
        XCTAssertEqual(main.translation.items(header: true), [])
        XCTAssertEqual(main.translation.items(header: false), [])
    }

    func testPreferencesKeepThePaywallAndReadOldFiles() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("client-prefs-" + UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"powerSaving":true,"lowBattery":20,"liquidGlass":false,"powerKeys":[],"translateChats":false,"rightToLeftInterface":true,"ignoredCodes":["de"]}"#.utf8).write(to: file)
        var stored = ClientPreferences.load(from: file)
        XCTAssertEqual(stored.ignoredCodes, ["de"])
        XCTAssertFalse(stored.translateChats)
        XCTAssertNil(stored.paywall)
        stored.paywall = .initialize()
        ClientPreferences.save(stored, to: file)
        XCTAssertEqual(ClientPreferences.load(from: file), stored)
        XCTAssertTrue(ClientPreferences.Stored().translateChats)
    }
}
