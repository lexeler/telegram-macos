import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

typealias EngineItem = TelegramEngine.EngineData.Item

extension Message: @retroactive Equatable {
    public static func == (lhs: Message, rhs: Message) -> Bool { lhs.id == rhs.id && lhs.stableVersion == rhs.stableVersion }
}

final class ClientTranslated {
    typealias State = ChatLiveTranslateContext.State

    private let account: PeerId
    private var own: [MessageId: (version: UInt32, isForeign: Bool)] = [:]
    private(set) var state = State.default

    init(_ account: PeerId) { self.account = account }

    var isActive: Bool { state.canTranslate && state.translate }

    func update(_ state: State) {
        if state.to != self.state.to { own = [:] }
        self.state = state
    }

    func result(_ message: Message) -> State.Result? {
        guard isActive, let found = state.replyTranslationResult(for: message) else { return nil }
        if message.effectivelyIncoming(account), message.author?.id != account { return found }
        if let known = own[message.id], known.version == message.stableVersion { return known.isForeign ? found : nil }
        let isForeign = canTranslateChatMessage(message, accountPeerId: account, toLang: state.to)
        own[message.id] = (message.stableVersion, isForeign)
        return isForeign ? found : nil
    }

    func isLoading(_ message: Message) -> Bool {
        if case .loading? = result(message) { return true }
        return false
    }

    func shown(_ message: Message) -> Message {
        guard isActive else { return message }
        var shown = message
        if case let .complete(language)? = result(message), let translation = message.translationAttribute(toLang: language) { shown = shown.translated(translation) }
        guard let reply = message.attributes.lazy.compactMap({ $0 as? ReplyMessageAttribute }).first, let source = message.associatedMessages[reply.messageId],
              let language = state.replyTranslationResult(for: source)?.toLang, let translation = source.translationAttribute(toLang: language) else { return shown }
        return shown.quoting(source.translated(translation), in: reply)
    }

    func shown(_ entry: MessageHistoryEntry) -> MessageHistoryEntry {
        guard isActive else { return entry }
        return MessageHistoryEntry(message: shown(entry.message), isRead: entry.isRead, location: entry.location, monthLocation: entry.monthLocation, attributes: entry.attributes)
    }
}

private extension Message {
    func translated(_ translation: TranslationMessageAttribute) -> Message {
        if let poll = media.first as? TelegramMediaPoll { return withUpdatedMedia([poll.translated(translation)] + media.dropFirst()) }
        guard !translation.text.isEmpty else { return self }
        return withUpdatedText(translation.text).withUpdatedAttributes(attributes.filter { !($0 is TextEntitiesMessageAttribute) } + [TextEntitiesMessageAttribute(entities: translation.entities)])
    }

    func quoting(_ source: Message, in reply: ReplyMessageAttribute) -> Message {
        var associated = associatedMessages
        associated[source.id] = source
        let attributes = attributes.map { $0 === reply ? ReplyMessageAttribute(messageId: reply.messageId, threadMessageId: reply.threadMessageId, quote: nil, isQuote: false, innerSubject: reply.innerSubject) : $0 }
        return Message(stableId: stableId, stableVersion: stableVersion, id: id, globallyUniqueId: globallyUniqueId, groupingKey: groupingKey, groupInfo: groupInfo, threadId: threadId, timestamp: timestamp, flags: flags, tags: tags,
                       globalTags: globalTags, localTags: localTags, customTags: customTags, forwardInfo: forwardInfo, author: author, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: associated,
                       associatedMessageIds: associatedMessageIds, associatedMedia: associatedMedia, associatedThreadInfo: associatedThreadInfo, associatedStories: associatedStories)
    }
}

final class ClientTranslation {
    private struct Facts: Equatable {
        let language: String
        let showsBar: Bool
        let showsItem: Bool
        let isPremium: Bool
    }

    private static let height = 36.0, morph = 0.2
    private static let actions: Set<String> = ["toggle", "language", "tone", "hide", "ignore"]

    private unowned let app: ClientApp
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let pages: ClientPages
    private let screen: Screen
    private let watching = MetaDisposable()
    private let knowing = MetaDisposable()
    private weak var history: ClientHistory?
    private var live: ChatLiveTranslateContext?
    private var facts: Facts?
    private var width: CGFloat = 0
    private var morphing: ClientTimer?
    private(set) var state = ChatLiveTranslateContext.State.default

    private var preferences: ClientPreferences { pages.account.preferences }

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, labels: ClientLabels, pages: ClientPages) throws {
        (self.app, self.account, self.engine, self.labels, self.pages) = (app, account, engine, labels, pages)
        screen = try app.screen("chat.header.translate", background: "background", libraries: { _ in })
        screen.resized = { [weak self] size in
            guard let self, abs(size.width - self.width) > 0.5 else { return }
            self.width = size.width
            self.push()
        }
        screen.emitted = { [weak self] name, _ in
            switch name {
            case "toggleTranslation": self?.toggle()
            case "translationMenu": self?.choose()
            default: return false
            }
            return true
        }
        app.place(screen, "translation")
        let isSample = app.sample
        let known = combineLatest(preferences.translationLanguage, engine.data.subscribe(EngineItem.Configuration.App()), engine.data.subscribe(EngineItem.Peer.Peer(id: account.peerId))) |> map { language, configuration, own in
            func allows(_ key: String) -> Bool { (AppConfigTranslateState(rawValue: configuration.data?[key] as? String ?? "enabled") ?? .disabled).canTranslate }
            return Facts(language: language, showsBar: allows("translations_auto_enabled"), showsItem: allows("translations_manual_enabled"), isPremium: isSample || own?.isPremium == true)
        }
        knowing.set((known |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] facts in
            guard let self else { return }
            let old = self.facts
            self.facts = facts
            if old?.language != facts.language || old?.showsBar != facts.showsBar { self.follow(self.history) }
        }))
    }

    deinit {
        watching.dispose()
        knowing.dispose()
    }

    static func returns(_ data: CachedPeerData?, own: Bool, _ pages: ClientPages) -> Bool {
        let isHidden = (data as? CachedChannelData)?.flags.contains(.translationHidden) ?? (data as? CachedGroupData)?.flags.contains(.translationHidden) ?? (data as? CachedUserData)?.flags.contains(.translationHidden) ?? false
        let facts: Value = ["translationHidden": .bool(isHidden), "translateChats": .bool(pages.account.preferences.snapshot.translateChats), "thread": false, "selfView": .bool(own), "secretView": false]
        return pages.menus.ask("peer.info.header-policy", "translate", [facts], from: "result").isTruthy
    }

    static func enable(_ id: PeerId, _ engine: TelegramEngine) {
        let _ = updateChatTranslationStateInteractively(engine: engine, peerId: id) {
            var state = $0
            state.isEnabled = true
            return state
        }.start()
        let _ = engine.messages.togglePeerMessagesTranslationHidden(peerId: id, hidden: false).start()
    }

    func follow(_ history: ClientHistory?) {
        watching.set(nil)
        (self.history, live) = (history, nil)
        apply(.default)
        guard let history, let facts, !history.isScheduled, history.peerId.namespace != Namespaces.Peer.SecretChat, history.peerId != account.peerId else { return }
        let live = ChatLiveTranslateContext(peerId: history.peerId, environment: environment(facts))
        self.live = live
        history.approached = { [weak self] in self?.translate($0) }
        watching.set((live.state |> deliverOnMainQueue).start(next: { [weak self] in self?.apply($0) }))
    }

    private func environment(_ facts: Facts) -> ChatTranslationEnvironment {
        let preferences = preferences, isSample = app.sample, postbox = account.postbox
        return ChatTranslationEnvironment(account: account, engine: engine, settings: preferences.application, language: .single(facts.language), baseLanguage: { facts.language }, isAvailable: { facts.showsBar },
                                          isPremium: { isSample || $0.isPremium }, translate: isSample ? { ids, language, _ in ClientSample.translate(postbox, ids, to: language) } : nil,
                                          countPaywall: { preferences.countPaywall() }, summaryFailed: { _ in })
    }

    private func translate(_ messages: [Message]) {
        let messages = messages.filter { $0.id.namespace == Namespaces.Message.Cloud }
        let written = messages.filter { !$0.text.isEmpty || $0.media.first is TelegramMediaPoll }
        let replies = messages.compactMap { message in message.attributes.lazy.compactMap { $0 as? ReplyMessageAttribute }.first.flatMap { message.associatedMessages[$0.messageId] } }.filter { !$0.text.isEmpty }
        if !written.isEmpty || !replies.isEmpty { live?.translate(written, replies: replies) }
    }

    private func apply(_ state: ChatLiveTranslateContext.State) {
        let isTurned = self.state.canTranslate && state.canTranslate && self.state.translate != state.translate
        self.state = state
        history?.translate(state)
        if isTurned {
            morphing = ClientTimer(Self.morph, repeats: false) { [weak self] in
                self?.morphing = nil
                self?.push()
            }
        }
        push()
        app.show(["translation": .bool(state.canTranslate)])
    }

    private func push() {
        let actions = screen.images.size("icon.chatHeaderTranslateActions") ?? .zero
        screen.show(["width": .double(Double(width)), "panel": [
            "translation": ChatTranslationRecords.bar(from: state.from, to: state.to, isTranslated: state.translate), "actionsWidth": .double(Double(actions.width)), "actionsHeight": .double(Double(actions.height)),
            "backingScale": .double(Screen.scale), "height": .double(Self.height), "width": .double(Double(width)), "resize": 0, "resizeCurve": "easeOut", "morph": .double(morphing == nil ? 0 : Self.morph),
        ]])
    }

    func items(header: Bool, restricted: Bool = false) -> [Value] {
        guard let facts, live != nil else { return [] }
        let data = ChatTranslationRecords.menu(header: header, allowed: state.canTranslate, restricted: restricted, active: state.translate, paywall: state.paywall, from: state.from, to: state.to, tone: state.tone,
                                               local: facts.language) { labels.text($0) }
        return ClientMenus.kept(pages.menus.ask("chat.translation.menu", "menu", [data], from: "items").asList ?? [], Self.actions)
    }

    private func choose() {
        app.choose(items(header: false)) { [weak self] in _ = self?.perform($0) }
    }

    func perform(_ pick: Value) -> Bool {
        let value = pick.asList?.last?.asString ?? ""
        switch ClientMenus.name(pick) {
        case "toggle": toggle()
        case "language": live?.translate(toLang: value)
        case "tone": if let tone = TranslationTone(rawValue: value) { live?.setTone(tone) }
        case "hide": hide()
        case "ignore": preferences.ignore(state.from)
        default: return false
        }
        return true
    }

    private func toggle() {
        guard state.translate || facts?.isPremium == true else {
            return pages.ask(ClientDialog(title: labels.text("Premium.Boarding.Translate.Title"), text: labels.text("Premium.Boarding.Translate.Info"), single: true))
        }
        live?.toggleTranslate()
    }

    private func hide() {
        guard let id = history?.peerId else { return }
        let _ = engine.messages.togglePeerMessagesTranslationHidden(peerId: id, hidden: true).start()
        let _ = (engine.data.get(EngineItem.Peer.Peer(id: id)) |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self, let peer = peer?._asPeer() else { return }
            let kind = self.labels.kind(peer), isBot = (peer as? TelegramUser)?.botInfo != nil
            let text = self.pages.menus.ask("chat.controller.toasts", "format", [["kind": "translationHidden", "peer": ["isChannel": .bool(kind == "channel"), "isGroup": .bool(kind == "group"), "isSupergroup": .bool(kind == "supergroup"), "isBot": .bool(isBot)]]])
            self.app.toast(text.asString ?? "")
        })
    }

    private func source(_ message: Message) -> (key: String, text: String, entities: [MessageTextEntity])? {
        guard message.id.peerId.namespace != Namespaces.Peer.SecretChat, !message.attributes.contains(where: { $0 is RichTextMessageAttribute }) else { return nil }
        if let poll = message.media.first as? TelegramMediaPoll {
            let (text, entities) = poll.textForTranslation
            return ("poll", text, entities)
        }
        return message.text.isEmpty ? nil : ("message", message.text, message.textEntitiesAttribute?.entities ?? [])
    }

    func facts(_ message: Message) -> [String: Value] {
        guard let facts, let source = source(message) else { return [:] }
        var isMuted = false
        if case let .complete(language)? = history?.translated.result(message) { isMuted = message.translationAttribute(toLang: language) != nil }
        let untranslated = Set(preferences.snapshot.ignoredCodes).union([facts.language]).map(Translate.canonicalLanguageCode).sorted()
        let language = Translate.detectLanguage(for: source.text).map { Value.string(Translate.canonicalLanguageCode($0)) } ?? .null
        return ["translateEnabled": .bool(facts.showsItem), "muteTranslate": .bool(isMuted), "untranslated": .list(untranslated.map(Value.string)), "translations": .record(LoomRecord([source.key: ["lang": language]]))]
    }

    func open(_ message: Message) {
        guard let facts, let source = source(message) else { return }
        let host = ClientTranslationHost(source.text, source.entities, id: app.sample ? nil : message.id, tone: { [weak self] in self?.live?.setTone($0) }, chat: { [weak self] in self?.live?.translate(toLang: facts.language) })
        let state: [String: Value] = ["seed": [
            "isInputMode": false, "dismissOnly": true, "hasSend": false, "hasTranslateEntireChat": true, "isRich": false, "canCopy": .bool(host.translateMessageId == nil), "fromCode": Translate.detectLanguage(for: source.text).map(Value.string) ?? "",
            "toCode": .string(Translate.normalizeLanguageCode(facts.language)), "text": .string(source.text), "entities": LoomInputRichText.displayRecords(source.entities), "fromRevealed": .bool(source.key == "poll"), "restoreSettings": false,
        ]]
        let screen = pages.make("translate.modal", state, backend: ClientTranslationBackend(pages.account, engine: engine, host: host)) { [weak app] libraries in
            libraries.implementAction("ui.toast") { arguments, _ in app?.toast(arguments.reversed().compactMap(\.asString).filter { !$0.isEmpty }.joined(separator: "\n")) }
        }
        guard let screen else { return }
        pages.show(screen, button: "Modal.OK", size: CGSize(width: 360, height: 0))
        live?.enablePaywall()
    }
}

final class ClientTranslationHost: LoomTranslateHost {
    let translateInputMode = false, translateIsRichMessage = false
    let translateText: String, translateEntities: [Any], translateBlocks: [(String, [Any])]
    let translateMessageId: (peerId: Int64, namespace: Int32, id: Int32)?
    let translateAlwaysUsePeerId: Int64? = nil, translateRichPage: Any? = nil
    var translateConfigMode: String { translateMessageId == nil ? "alternative" : "enabled" }
    private let tone: (TranslationTone) -> Void
    private let chat: () -> Void

    init(_ text: String, _ entities: [MessageTextEntity], id: MessageId?, tone: @escaping (TranslationTone) -> Void, chat: @escaping () -> Void) {
        (translateText, translateEntities, translateBlocks) = (text, entities, [(text, entities)])
        translateMessageId = id.map { ($0.peerId.toInt64(), $0.namespace, $0.id) }
        (self.tone, self.chat) = (tone, chat)
    }

    func translatePrepare(width: Double, collapsed: Double, minimum: Double) -> Double? { nil }
    func translateSetPage(_ page: Any?) {}
    func translateDisplayEntities(_ entities: [Any]) -> Value { LoomInputRichText.displayRecords(entities.compactMap { $0 as? MessageTextEntity }) }
    func translatePlainPreview(_ page: Any) -> (String, [Any]) { ("", []) }
    func translateObserveSettings(_ update: @escaping (String, String?, Bool, Any?, Value) -> Void) -> () -> Void { {} }
    func translateClearSettings() {}
    func translateCloudStyle(mode: String, language: String, emojify: Bool, ref: Any?) -> Any? { nil }
    func translateAlternative(text: String, from: String?, to: String, done: @escaping (String?, String?) -> Void) -> () -> Void {
        guard translateMessageId == nil else { return Translate.translateText(text: text, from: from, to: to).start(next: { done($0.detect, $0.result) }, error: { _ in done(nil, nil) }).dispose }
        done(from, ClientSample.translation(text) ?? text)
        return {}
    }
    func translateCopy(text: String, entities: [Any]) { _ = Screen.copy(text) }
    func translateApply(send: Bool, text: String, entities: [Any], page: Any?) {}
    func translateTone(_ tone: String) { self.tone(TranslationTone(rawValue: tone) ?? .neutral) }
    func translateEntireChat() { chat() }
    func translateOpenCocoon() {}
    func translateEditStyle(_ style: Any?, done: @escaping (Int64?, Bool) -> Void) {}
}

final class ClientTranslationBackend: LoomAppDataBackend {
    private let account: ClientAccount
    private let backend: LoomAppDataAccountBackend
    var hub: LoomAppDataHub { account.hub }

    init(_ account: ClientAccount, engine: TelegramEngine, host: ClientTranslationHost) {
        self.account = account
        backend = LoomAppDataAccountBackend(engine, LoomAppDataAccountHooks(folderSharing: { LoomFolderSharingEngine($0) }, hostObject: { key, _ in key == "translate.host" ? host : nil }))
    }

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void { account.start(request, emit) }

    func present(_ native: Any, for call: LoomCall) { account.present(native, for: call) }

    func setting(_ key: String) -> LoomAppSetting? { account.setting(key) }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) { backend.performTranslate(request, call) }
}
