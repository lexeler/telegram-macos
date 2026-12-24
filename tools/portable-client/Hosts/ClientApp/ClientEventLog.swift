import ClientDownloads
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientEventLogPage {
    var items: [AdminLogItem] = []
    var hasMore = true
    var isLoaded = false
}

protocol ClientEventLogFeed: AnyObject {
    var pages: Signal<ClientEventLogPage, NoError> { get }
    func more()
}

protocol ClientEventLogs: AnyObject {
    func feed(_ id: PeerId, _ filter: ChannelAdminEventLogFilter) -> ClientEventLogFeed
    func admins(_ id: PeerId) -> Signal<[RenderedChannelParticipant]?, NoError>
}

final class ClientEngineEventLogs: ClientEventLogs {
    private final class Feed: ClientEventLogFeed {
        private let context: ChannelAdminEventLogContext

        init(_ context: ChannelAdminEventLogContext, _ filter: ChannelAdminEventLogFilter) {
            self.context = context
            filter.isEmpty ? context.loadMoreEntries() : context.setFilter(filter)
        }

        var pages: Signal<ClientEventLogPage, NoError> {
            context.get() |> map { entries, hasMore, _, isLoaded in ClientEventLogPage(items: entries.map { AdminLogItem($0) }, hasMore: hasMore, isLoaded: isLoaded) }
        }

        func more() { context.loadMoreEntries() }
    }

    private let peers: TelegramEngine.Peers

    init(_ engine: TelegramEngine) { peers = engine.peers }

    func feed(_ id: PeerId, _ filter: ChannelAdminEventLogFilter) -> ClientEventLogFeed { Feed(peers.channelAdminEventLog(peerId: id), filter) }

    func admins(_ id: PeerId) -> Signal<[RenderedChannelParticipant]?, NoError> { peers.channelMembers(peerId: id, category: .admins, limit: 200) }
}

final class ClientEventLog: LoomAppDataBackend {
    static let page = "channel.eventlog", header = "channel.eventlog.header", filter = "channel.eventfilter"

    private let account: ClientAccount
    private let logs: ClientEventLogs
    private let peer: Peer
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let media: ClientMedia
    private let saver: FileSaver
    private weak var pages: ClientPages?
    private weak var screen: Screen?
    private weak var top: Screen?
    private let cache = ClientRows()
    private var feed: ClientEventLogFeed?
    private var items: [String: AdminLogItem] = [:]
    private var shown: (ids: [String], original: String) = ([], "")
    private var made: [String: (row: ClientRow, message: Message)] = [:]
    private var rows: [ClientRow] = []
    private var clock = ""
    private var width: CGFloat = 0
    private var facts: [Value] = []
    private var opensSearch = false
    private var hasMore = false

    init(_ peer: Peer, _ logs: ClientEventLogs, on pages: ClientPages) {
        (self.peer, self.logs, self.pages, account, labels, avatars) = (peer, logs, pages, pages.account, pages.labels, pages.avatars)
        media = ClientMedia(pages.account.account, engine: pages.account.engine, pictures: pages.avatars.pictures)
        saver = FileSaver(media.downloads) { [weak pages] in pages?.app.main?.saved($0) }
    }

    var hub: LoomAppDataHub { account.hub }

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void { account.start(request, emit) }

    func setting(_ key: String) -> LoomAppSetting? { account.setting(key) }

    func present(_ native: Any, for call: LoomCall) { account.present(native, for: call) }

    func startScoped(_ request: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard case let .recentActionsHistory(query, flags, admins) = request.fields else { return account.startScoped(request, call, emit) }
        let people = admins?.compactMap { $0.asString.flatMap { Int64($0) }.map { PeerId($0) } }
        let feed = logs.feed(peer.id, ChannelAdminEventLogFilter(query: query.isEmpty ? nil : query, events: AdminLogEventsFlags(rawValue: UInt32(flags)), adminPeerIds: people))
        self.feed = feed
        let disposable = (feed.pages |> deliverOnMainQueue).start(next: { [weak self] page in
            guard let self, self.feed === feed else { return }
            emit(self.receive(page))
        })
        return { [weak self] in
            disposable.dispose()
            if self?.feed === feed { self?.feed = nil }
        }
    }

    private func receive(_ page: ClientEventLogPage) -> Value {
        hasMore = page.isLoaded && page.hasMore
        items = Dictionary(page.items.map { (String($0.id), $0) }) { $1 }
        for item in page.items { if let actor = item.peers[item.peerId] { _ = avatars.name(actor) } }
        return (try? LoomValueEncoder.encode(AdminLogPage(events: page.items.map { AdminLogFact($0) }, more: page.hasMore, complete: page.isLoaded))) ?? .null
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        switch request.fields {
        case let .recentActionsMessages(ids, _, _, original):
            shown = (ids.compactMap(\.asString), original)
            layout()
        case .recentActionsLoadMore: feed?.more()
        case let .recentActionsMenu(items): pages?.choose(ClientMenus.kept(items, ["copy", "more"])) { call.send("menuPicked", [$0]) }
        case let .recentActionsOpenPeer(id): if let id = Int64(id) { pages?.profile(PeerId(id)) }
        case .recentActionsFocusMessage, .recentActionsPlayAudio, .recentActionsRestoreAudio: break
        default: account.perform(request, call)
        }
    }

    func write(_ request: LoomWriteRequest, _ call: LoomCall) {
        guard case let .recentActionsOpenFilters(selection) = request.fields else { return account.write(request, call) }
        call.onCancel((logs.admins(peer.id) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] admins in
            guard let self else { return }
            guard let admins else {
                pages?.ask(ClientFailure.text("UnknownError").dialog(labels))
                return call.fail("failed")
            }
            openFilters(admins, selection.map { .record($0) } ?? .null)
            call.reply()
        }).dispose)
    }

    private func openFilters(_ admins: [RenderedChannelParticipant], _ selection: Value) {
        for admin in admins { _ = avatars.name(admin.peer._asPeer()) }
        guard let model = try? LoomValueEncoder.encode(EventAdmins(channel: labels.kind(peer) == "channel", admins)) else { return }
        guard let pages, let sheet = pages.make(Self.filter, ["model": model, "selection": selection]) else { return }
        pages.show(sheet, button: "Modal.Done", size: CGSize(width: 350, height: 480)) { [weak screen] in _ = screen?.send("filtersApplied", [$0]) }
    }

    func install(_ libraries: LoomLibraries) {
        libraries.implement("app.rowData") { [cache] in cache.value($0.first?.asInt ?? 0) }
        libraries.implementAction("navigate.taggedMessages") { [weak self] _, _ in self?.pages?.unavailable() }
    }

    func attach(_ screen: Screen, _ header: Screen) {
        (self.screen, top) = (screen, header)
        media.changed = { [weak self] in self?.renew { Self.depends($0) } }
        media.advanced = { [weak self] in self?.advance() }
        screen.draw { [weak self, weak screen] name, canvas, rect in self?.draw(name, canvas, rect, on: screen) == true }
        screen.repainted = { [weak self] in self?.renew { _ in true } }
        screen.resized = { [weak self] size in
            guard let self, abs(size.width - width) > 0.5 else { return }
            width = size.width
            renew { _ in true }
        }
        screen.tapped = { [weak self] in self?.tap($0) }
        screen.opened = { [weak self] in self?.pages?.app.main?.visit($0) }
        screen.emitted = { [weak self] name, arguments in self?.handle(name, arguments) == true }
        header.draw { [weak header, avatars] in avatars.draw($0, $1, $2, on: header) }
        header.resized = { [weak header] size in
            header?.show(["navigation": ["barW": .double(Double(size.width)), "barH": .double(Double(size.height)), "barLeading": 0, "bar": ["back": ["kind": "back"]]]])
        }
        header.emitted = { [weak self, weak screen] name, arguments in
            if name == "focusSearch" { self?.opensSearch = true } else { screen?.send(name, arguments) }
            return true
        }
        header.settled = { [weak self, weak header] in
            if self?.opensSearch == true, header?.focus(on: "search") == true { self?.opensSearch = false }
            return false
        }
        let settled = screen.settled
        screen.settled = { [weak self] in
            self?.showHeader()
            self?.fill()
            return settled?() == true
        }
    }

    private func fill() {
        guard hasMore, let screen, let list = screen.scroller, list.maxScrollOffset <= 0 else { return }
        hasMore = false
        screen.send("earlier")
    }

    private func showHeader() {
        guard let screen, let top else { return }
        let facts = ["peerTitle", "barStatus", "searching"].map(screen.value)
        guard facts != self.facts else { return }
        if facts[2] != self.facts.last { top.send("setSearching", [facts[2]]) }
        self.facts = facts
        top.show(["peerTitle": facts[0], "barStatus": facts[1]])
    }

    private func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect, on screen: Screen?) -> Bool {
        if media.draw(name, canvas, rect, on: screen) || avatars.draw(name, canvas, rect, on: screen) { return true }
        guard name.hasPrefix("media:"), case let .changePhoto(_, photo)? = items[String(name.dropFirst(6))]?.action else { return false }
        let edge = Double(rect.width) * Screen.scale, sizes = photo.0.sorted { $0.dimensions.width < $1.dimensions.width }
        guard let resource = (sizes.first { Double($0.dimensions.width) >= edge } ?? sizes.last)?.resource else { return false }
        avatars.pictures.image(ClientResource(resource: resource, reference: .standalone(resource: resource), type: .avatar, peerId: nil), edge: edge)?.draw(canvas, rect, Radii(Double(rect.width) / 2))
        return true
    }

    private var bubble: ClientBubble? { screen.map { ClientBubble(screen: $0, labels: labels, account: account.account.peerId, width: width, media: media, avatars: avatars, isLog: true) } }

    private static func depends(_ message: Message) -> Bool {
        message.media.contains { ($0 as? TelegramMediaFile)?.isVideo == true } || message.media.isEmpty && message.text.utf16.count <= 16 && !message.text.allSatisfy(\.isASCII)
    }

    private func renew(_ stale: (Message) -> Bool) {
        made = made.filter { !stale($0.value.message) }
        layout()
    }

    private func layout() {
        guard width > 0, let screen, let bubble else { return }
        made = made.filter { items[$0.key] != nil }
        rows = shown.ids.compactMap { id in
            if made[id] == nil { made[id] = row(id, bubble) }
            return made[id]?.row
        }
        cache.trim(Set(rows.map(\.key)))
        screen.show(["rows": .list(rows.map { cache.row($0.key, $0.data, height: $0.height) })])
        advance()
    }

    private func row(_ id: String, _ bubble: ClientBubble) -> (ClientRow, Message)? {
        guard let item = items[id], let found = item.message(original: shown.original)?.withUpdatedStableId(stableId: item.stableId) else { return nil }
        var message = found
        if case let .Loaded(page)? = (found.media.first as? TelegramMediaWebpage)?.content, found.originalText != nil, let old = (page.image as Media?) ?? page.file { message = found.withUpdatedMedia(found.media + [old]) }
        if let event = labels.event(message), !ClientCallCard.handles(message) {
            if let icon = event.icon { media.custom(icon, message) }
            return (bubble.service(event, key: Int(item.stableId), kind: "action"), message)
        }
        let attributes = MutableMessageHistoryEntryAttributes(authorIsContact: false)
        return (bubble.row(MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: attributes), previous: nil, next: nil), message)
    }

    private func message(_ key: Int) -> Message? { made.values.first { $0.row.key == key }?.message }

    private func advance() {
        guard let bubble else { return }
        var live = rows.compactMap(\.file)
        if let player = media.player, let message = made.values.first(where: { $0.message.id == player.message })?.message, let item = media.item(message) {
            let clock = "\(player.state) \(labels.length(player.duration - player.position))"
            if item.kind == .video, clock != self.clock {
                self.clock = clock
                return renew { $0.id == message.id }
            }
            live.append(item)
        }
        screen?.show(["live": .record(LoomRecord(Dictionary(live.map { ($0.row, bubble.live($0)) }) { $1 }))])
    }

    private func handle(_ name: String, _ arguments: [Value]) -> Bool {
        guard name == "drawnRow" || name.hasPrefix("chatAudio"), let key = arguments.first.flatMap({ $0.asInt ?? $0.asString.flatMap { Int($0) } }) else { return false }
        if name.hasPrefix("chatAudio") {
            guard let item = message(key).flatMap(media.item) else { return true }
            guard name == "chatAudio" else { return seek(item, arguments) }
            item.kind == .file ? save(item) : play(item)
        } else if arguments.count > 1, let message = message(key) {
            if arguments[1].asString == "menu" { menu(message) }
            if arguments[1].asString == "reply", case let .message(id)? = rows.first(where: { $0.key == key })?.regions.lazy.map(\.action).first(where: { if case .message = $0 { true } else { false } }) { pages?.reveal(id) }
        }
        return true
    }

    private func seek(_ item: ClientItem, _ scrub: [Value]) -> Bool {
        if scrub.count > 2, scrub[2].isTruthy, let share = scrub[1].asDouble, let player = media.player, player.key == item.key, player.message == item.message { player.seek(share) }
        return true
    }

    private func tap(_ point: CGPoint) {
        guard let (key, local) = screen?.row(at: point), let row = rows.first(where: { $0.key == key }) else { return }
        switch row.regions.first(where: { $0.frame.contains(local) })?.action {
        case let .message(id)?: pages?.reveal(id)
        case let .peer(id)?: pages?.profile(id)
        case let .play(item)?: play(item)
        case let .press(item)?: save(item)
        default: break
        }
    }

    private func play(_ item: ClientItem) {
        pages?.app.main?.media.stop()
        media.toggle(item)
    }

    private func save(_ item: ClientItem) { if let source = media.source(item) { saver.press(source) } }

    private func menu(_ message: Message) {
        guard let main = pages?.app.main else { return }
        let item = media.item(message)
        let facts: [String: Value] = [
            "log": true, "protected": .bool(media.isProtected(message)), "textLayout": .bool(!message.text.isEmpty), "textCopyAllowed": true, "knownPlainPeer": true, "peerAlive": true, "mode": "history", "chatMode": "history",
            "media": item.map { $0.isGuarded || $0.kind == .sticker } ?? true ? .null : ["kind": item?.kind == .photo ? "image" : "file"],
        ]
        pages?.choose(main.menus.items("chat.message.menu", facts, supported: ["copyLayout", "saveFile", "saveImage"])) { [weak self] in
            switch ClientMenus.name($0) {
            case "copyLayout": _ = Screen.copy(message.text)
            case "saveFile", "saveImage": if let self, let source = item.flatMap(self.media.source) { self.saver.saveAs(source) }
            default: break
            }
        }
    }
}

extension Screen {
    func row(at point: CGPoint) -> (key: Int, local: CGPoint)? {
        var found: (key: Int, local: CGPoint)?
        root.forEachDescendant { element in
            guard found == nil, element.style.id.hasPrefix("m"), let key = Int(element.style.id.dropFirst()) else { return }
            var pose = Painter.pose(element), parent = element.parent
            while let outer = parent {
                if outer.kind.isScroll { pose = pose.then(.translation(-Double(outer.scrollOffset.x), -Double(outer.scrollOffset.y))) }
                if !outer.kind.isTransparent { pose = pose.then(Painter.pose(outer)) }
                parent = outer.parent
            }
            let origin = pose.apply(.zero), local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            if CGRect(origin: .zero, size: element.frame.size).contains(local) { found = (key, local) }
        }
        return found
    }
}

extension ClientPages {
    func openEventLog(_ id: PeerId) {
        let _ = (account.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> deliverOnMainQueue).start(next: { [weak self] peer in
            if let self, let peer = peer?._asPeer() { openEventLog(peer, account.eventLogs) }
        })
    }

    func openEventLog(_ peer: Peer, _ logs: ClientEventLogs) {
        guard current != ClientEventLog.page else { return }
        let log = ClientEventLog(peer, logs, on: self), own = account.account.peerId
        let state: [String: Value] = [
            "chat": (try? LoomValueEncoder.encode(EventPeer(peer))) ?? .null, "accountId": .string(String(own.toInt64())), "dateSettings": labels.dateSettings,
        ]
        guard let screen = make(ClientEventLog.page, state, background: "card", backend: log, extend: { log.install($0) }),
              let header = make(ClientEventLog.header, ["peerId": .string(String(peer.id.toInt64()))]) else { return }
        _ = avatars.name(peer)
        push(ClientEventLog.page, screen, header: header, button: "searchButton")
        log.attach(screen, header)
    }
}
