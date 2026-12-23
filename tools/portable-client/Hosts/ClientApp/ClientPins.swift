import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientHiddenPins {
    private static let limit = 100
    private let file: URL
    private var ids: [String: [Int32]]

    init(_ file: URL) {
        self.file = file
        ids = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: [Int32]].self, from: $0) } ?? [:]
    }

    private static func key(_ id: PeerId) -> String { String(id.toInt64()) }

    func contains(_ id: MessageId) -> Bool { ids[Self.key(id.peerId)]?.contains(id.id) == true }

    func hide(_ hidden: [MessageId]) {
        for id in hidden where !contains(id) { ids[Self.key(id.peerId), default: []].append(id.id) }
        ids = ids.mapValues { Array($0.suffix(Self.limit)) }
        do { try JSONEncoder().encode(ids).write(to: file, options: .atomic) } catch { Log.warn("\(error)") }
    }
}

final class ClientPins {
    private struct Shown {
        let message: Message
        let index: Int
        let total: Int

        func isSame(_ other: Shown) -> Bool {
            message.id == other.message.id && message.stableVersion == other.message.stableVersion && index == other.index && total == other.total
        }
    }

    private static let count = 100
    private static let height: CGFloat = 40
    private static let mediaInset = 36
    private static let thumbnail = "client-pin:"

    weak var main: ClientMain?
    private(set) var pins: [Message] = []
    private(set) var list: ClientHistory?
    private unowned let app: ClientApp
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let media: ClientMedia
    private let avatars: ClientAvatars
    private let hidden: ClientHiddenPins
    private let screen, action, plans, policy: Screen
    private let watching = MetaDisposable()
    private let updating = MetaDisposable()
    private var place: PeerAndThreadId?
    private var canUnpin = false
    private var canUnpinAll = false
    private var newest: MessageId?
    private var passed: (id: MessageId, isSeen: Bool)?
    private var shown: Shown?
    private var motion: Value = [:]
    private var rows: [(slot: Int, message: Message, title: String)] = []
    private var settling: ClientTimer?
    private var isPending = false
    private var width: CGFloat = 0
    private var actionSize = CGSize.zero

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, labels: ClientLabels, media: ClientMedia, avatars: ClientAvatars) throws {
        (self.app, self.account, self.engine, self.labels, self.media, self.avatars) = (app, account, engine, labels, media, avatars)
        hidden = ClientHiddenPins(URL(fileURLWithPath: account.basePath).appendingPathComponent("client-hidden-pins.json"))
        plans = try app.screen("chat.header.stack", libraries: { _ in })
        policy = try app.screen("chat.screen.mode-policy", libraries: { _ in })
        action = try app.screen("chat.input.state", background: "card", libraries: { _ in })
        screen = try app.screen("chat.header.pinned", background: "card", libraries: { [weak app] libraries in
            libraries.implementAsync("ui.menu") { arguments, call in app?.choose(arguments.first?.asList ?? []) { call.reply($0) } }
        })
        screen.resized = { [weak self] size in
            guard let self, abs(size.width - self.width) > 0.5 else { return }
            self.width = size.width
            self.push()
        }
        action.resized = { [weak self] size in
            guard let self, size != self.actionSize else { return }
            self.actionSize = size
            self.showAction()
        }
        action.repainted = { [weak self] in self?.showAction() }
        action.emitted = { [weak self] name, _ in
            guard name == "partTap" else { return false }
            self?.dismissAll()
            return true
        }
        screen.draw { [weak self] name, canvas, rect in self?.draw(name, canvas, rect) ?? false }
        screen.repainted = { [weak self] in self?.push() }
        screen.emitted = { [weak self] name, _ in self?.handle(name) ?? false }
    }

    deinit {
        watching.dispose()
        updating.dispose()
    }

    static func allows(_ peer: Peer?) -> Bool {
        if let channel = peer as? TelegramChannel {
            if case .broadcast = channel.info, channel.hasPermission(.editAllMessages) { return true }
            return channel.hasPermission(.pinMessages)
        }
        if let group = peer as? TelegramGroup { return group.role != .member || group.defaultBannedRights?.flags.contains(.banPinMessages) != true }
        return true
    }

    private static func allowsAll(_ peer: Peer?, _ data: CachedPeerData?) -> Bool {
        if let channel = peer as? TelegramChannel { return channel.hasPermission(.pinMessages) }
        return allows(peer) && (data as? CachedUserData)?.canPinMessages != false
    }

    func follow(_ place: PeerAndThreadId?) {
        closeList()
        (self.place, pins, newest, passed, shown, motion, rows, settling, isPending) = (place, [], nil, nil, nil, [:], [], nil, false)
        updating.set(nil)
        app.show(["pins": false])
        guard let place else { return watching.set(nil) }
        let view = account.viewTracker.aroundMessageHistoryViewForLocation(place.location, index: .upperBound, anchorIndex: .upperBound, count: Self.count, fixedCombinedReadStates: nil, tag: .tag(.pinned))
        watching.set((combineLatest(view, account.postbox.peerView(id: place.peerId)) |> deliverOnMainQueue).start(next: { [weak self] update, peer in
            guard let self, self.place == place else { return }
            (self.canUnpin, self.canUnpinAll) = (Self.allows(peerViewMainPeer(peer)), Self.allowsAll(peerViewMainPeer(peer), peer.cachedData))
            if update.0.isLoading, update.0.entries.isEmpty { return self.showList() }
            self.pins = update.0.entries.map(\.message)
            if let passed = self.passed, !self.pins.contains(where: { $0.id == passed.id }) { self.passed = nil }
            self.refresh()
            self.pins.isEmpty ? self.closeList() : self.showList()
        }))
    }

    func look(_ visible: [MessageId]) {
        let last = visible.max(), before = passed
        if let passed {
            if visible.contains(passed.id) { self.passed?.isSeen = true } else if passed.isSeen { self.passed = nil }
        }
        guard last != newest || before != nil && passed == nil else { return }
        newest = last
        refresh()
    }

    private func plan(_ handler: String, _ facts: [String: Value]) -> [String: Value]? {
        var result: Value?
        plans.emitted = { name, arguments in
            if name == "headerResult" { result = arguments.first }
            return true
        }
        plans.send(handler, [.record(LoomRecord(facts))])
        plans.emitted = nil
        return result?.fields.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key, $0.value) }) }
    }

    private func choose() -> Shown? {
        let facts: [Value] = pins.map { pin in
            ["sameThread": .bool(pin.threadId == place?.threadId), "accountThread": .bool(pin.threadId == account.peerId.toInt64()), "inRange": .bool(newest.map { pin.id <= $0 } ?? false),
             "dismissed": .bool(hidden.contains(pin.id)), "atLimit": .bool(passed.map { pin.id >= $0.id } ?? false)]
        }
        policy.send("format", [["kind": "pinnedIndex", "thread": .bool(place?.threadId != nil), "pins": .list(facts)]])
        guard let index = policy.value("output").asInt, pins.indices.contains(index), !hidden.contains(pins[index].id) else { return nil }
        return Shown(message: pins[index], index: pins.count - 1 - index, total: pins.count)
    }

    private func refresh() {
        guard let next = choose() else {
            (shown, motion, rows, settling) = (nil, [:], [], nil)
            return app.show(["pins": false])
        }
        if let shown, shown.isSame(next) { return }
        let old = shown
        let facts: [String: Value] = [
            "previous": motion, "tasks": false, "total": .int(next.total), "index": .int(next.index), "latest": .bool(next.index == 0), "previousLatest": old.map { .bool($0.index == 0) } ?? .null,
            "animated": .bool(old != nil), "changedMessage": .bool(old?.message.id != next.message.id), "sameTranslation": true, "newer": .bool(old.map { next.message.id > $0.message.id } ?? false),
            "now": .double(ClientPictures.now), "capture": ["opacity": 0],
        ]
        guard let made = plan("pinnedChange", facts.merging(actions(next.message)) { $1 }), let slot = made["key"]?.asInt else { return }
        shown = next
        motion = .record(LoomRecord(made))
        rows.removeAll { $0.slot == slot }
        rows.append((slot, next.message, made["header"]?.asString ?? labels.text("Chat.Header.PinnedMessage")))
        if rows.count > 1 {
            settling = ClientTimer(0.2, repeats: false) { [weak self] in
                guard let self, let settled = self.plan("pinnedSettled", ["motion": self.motion, "key": .int(slot)]) else { return }
                self.motion = .record(LoomRecord(settled))
                self.rows.removeAll { $0.slot != slot }
                self.push()
            }
        }
        push()
        app.place(screen, "pins")
        app.show(["pins": true])
    }

    private static func call(_ message: Message) -> String? {
        guard case let .Loaded(page)? = (message.media.first as? TelegramMediaWebpage)?.content, page.type == "telegram_call" else { return nil }
        return page.url
    }

    private static func button(_ message: Message) -> ReplyMarkupButton? {
        guard let markup = message.attributes.lazy.compactMap({ $0 as? ReplyMarkupMessageAttribute }).first, markup.flags.contains(.inline), markup.rows.count == 1, markup.rows[0].buttons.count == 1 else { return nil }
        return markup.rows[0].buttons.first
    }

    private func actions(_ message: Message) -> [String: Value] {
        ["telegramCall": .bool(Self.call(message) != nil), "markupTitle": Self.button(message).map { .string($0.title) } ?? .null]
    }

    private func picture(_ message: Message) -> ClientItem? {
        guard !message.containsSecretMedia, let item = media.describe(message), [.photo, .video, .animation, .round].contains(item.kind), item.still != nil || item.tiny != nil else { return nil }
        return item
    }

    private func row(_ row: (slot: Int, message: Message, title: String)) -> Value {
        let title = ClientRun(text: row.title, weight: "medium", color: "text"), text = labels.preview(row.message).replacingOccurrences(of: "\n", with: " "), body = ClientRun(text: text, color: "text")
        let head = screen.text([title.span(screen)]).size, line = screen.text([body.span(screen)]).size, item = picture(row.message)
        return ["slot": .int(row.slot), "glyphs": false, "header": [title.value(row.title)], "message": [body.value(text)], "headerLabel": .string(row.title), "messageLabel": .string(text),
                "headerHeight": .double(ceil(Double(head.height))), "messageHeight": .double(ceil(Double(line.height))), "height": .double(ceil(Double(head.height)) + ceil(Double(line.height)) + 6),
                "hasMedia": .bool(item != nil), "mediaInset": .int(item == nil ? 0 : Self.mediaInset), "thumbImage": .string(item == nil ? "" : Self.thumbnail + String(row.slot)), "thumbRound": .bool(item?.kind == .round),
                "poll": "", "hasPoll": false, "pollW": 0, "pollH": 0]
    }

    private func push() {
        guard width > 0, let shown, let layout = plan("pinnedLayout", ["width": .double(Double(width))].merging(actions(shown.message)) { $1 }),
              let content = plan("pinnedRows", ["motion": motion, "layout": .record(LoomRecord(layout)), "rows": .list(rows.map(row))]) else { return }
        let panel: [String: Value] = [
            "totalCount": .int(shown.total), "pinIndex": .int(shown.index), "scale": .double(Screen.scale), "dismiss": .string(shown.total > 1 ? "client.pins.list" : "client.pins.close"), "dismissWidth": 24, "dismissHeight": 24,
            "tasks": false, "protect": false, "pending": isPending ? "dismiss" : .null,
        ]
        screen.show(["width": .double(Double(width)), "panel": .record(LoomRecord(content.merging(actions(shown.message)) { $1 }.merging(panel) { $1 }))])
    }

    private func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard name.hasPrefix(Self.thumbnail), let slot = Int(name.dropFirst(Self.thumbnail.count)), let row = rows.first(where: { $0.slot == slot }), let item = picture(row.message) else { return false }
        let isVeiled = row.message.attributes.contains { $0 is MediaSpoilerMessageAttribute }, radii = Radii(item.kind == .round ? Double(rect.width) / 2 : 2)
        let still = isVeiled ? nil : item.still.flatMap { media.pictures.image($0, edge: 100 * Screen.scale) }
        guard let image = still ?? item.tiny.flatMap(media.pictures.tiny), image.size.width > 0, image.size.height > 0 else {
            canvas.fill(rect, Ink(0.5, 0.5, 0.5, 0.25))
            return true
        }
        let scale = max(rect.width / image.size.width, rect.height / image.size.height), whole = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(canvas, rect, radii, picture: CGRect(x: rect.midX - whole.width / 2, y: rect.midY - whole.height / 2, width: whole.width, height: whole.height))
        return true
    }

    private func handle(_ name: String) -> Bool {
        guard let shown else { return false }
        switch name {
        case "openPinned":
            passed = (shown.message.id, false)
            main?.history?.reveal(shown.message.id)
            refresh()
        case "dismissPinned" where shown.total > 1: openList(at: shown.message.id)
        case "dismissPinned", "hidePinned": canUnpin ? unpin(shown.message.id) : hide([shown.message.id])
        case "activatePinnedButton":
            if let call = Self.call(shown.message) {
                app.visit(call)
            } else if let main, let history = main.history, let button = Self.button(shown.message) {
                main.history(history, press: button, in: shown.message)
            }
        default: return false
        }
        return true
    }

    private func hide(_ ids: [MessageId]) {
        hidden.hide(ids)
        refresh()
    }

    func unpin(_ id: MessageId) {
        app.ask(ClientDialog(title: labels.text("Chat.Confirm.Unpin.Header"), text: labels.text("Chat.Confirm.Unpin"), ok: labels.text("Chat.Confirm.Unpin.OK"))) { [weak self] in
            if $0 == "ok" { self?.update(.clear(id: id), id) }
        }
    }

    func update(_ update: PinnedMessageUpdate, _ id: MessageId) {
        let request = app.sample ? ClientSample.pin(account.postbox, update) : engine.messages.requestUpdatePinnedMessage(peerId: id.peerId, update: update) |> ignoreValues
        perform(request)
    }

    private func perform(_ request: Signal<Never, UpdatePinnedMessageError>) {
        guard !isPending else { return }
        isPending = true
        push()
        let finish: (Bool) -> Void = { [weak self] failed in
            guard let self else { return }
            self.isPending = false
            self.push()
            if failed { self.main?.failed() }
        }
        updating.set((request |> deliverOnMainQueue).start(error: { _ in finish(true) }, completed: { finish(false) }))
    }

    private func openList(at id: MessageId) {
        guard list == nil, let main, let place else { return }
        do {
            let made = try ClientHistory(app, account: account, place: place, tag: .tag(.pinned), media: media, avatars: avatars, delegate: main)
            list = made
            media.stop()
            app.place(made.screen, "history")
            made.reveal(id)
            showList()
        } catch {
            Log.warn("\(error)")
        }
    }

    private func showList() {
        guard list != nil else { return }
        app.place(action, "pinned-action")
        app.show(["pinned": ["count": .int(pins.count)]])
        showAction()
    }

    private func showAction() {
        let title = canUnpinAll ? labels.text("Chat.Pinned.UnpinAll", pins.count) : labels.text("Chat.Pinned.DontShow")
        action.send("update", [["kind": "action", "mode": "plain", "key": .string(title), "title": .string(title), "w": .double(Double(actionSize.width)), "h": .double(Double(actionSize.height))]])
    }

    func closeList() {
        guard list != nil else { return }
        list = nil
        media.stop()
        app.show(["pinned": .null])
        if let history = main?.history {
            history.attach()
            app.place(history.screen, "history")
        }
    }

    func show(_ id: MessageId) {
        closeList()
        main?.history?.reveal(id)
    }

    private func dismissAll() {
        guard let place, !pins.isEmpty else { return }
        guard canUnpinAll else {
            hide(pins.map(\.id))
            return closeList()
        }
        app.ask(ClientDialog(text: labels.text("Chat.UnpinAllMessagesConfirmation", pins.count), ok: labels.text("Chat.Confirm.Unpin.OK"))) { [weak self] in
            guard let self, $0 == "ok", self.place == place else { return }
            let request = self.app.sample ? ClientSample.unpin(self.account.postbox, self.pins.map(\.id)) : self.engine.messages.requestUnpinAllMessages(peerId: place.peerId, threadId: place.threadId)
            self.closeList()
            self.perform(request)
        }
    }
}

extension ClientMain {
    func shows(_ history: ClientHistory) -> Bool { self.history === history || pinned.list === history }
}
