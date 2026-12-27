import HiddenChats; import InputDataUI; import LoomCore; import LoomTelegramAPI; import LoomUI; import Postbox; import SwiftSignalKit; import TelegramContext; import TelegramCore; import TelegramEngineBackend

final class AffiliatePage: LoomAppDataHost, LoomBoundLibrary {
    private final class Store {
        static let sorts: [(String, EngineSuggestedStarRefBotsContext.SortMode)] = [("date", .date), ("profitability", .profitability), ("revenue", .revenue)]
        let suggested: [String: EngineSuggestedStarRefBotsContext], connected: EngineConnectedStarRefBotsContext?
        var items: [EngineSuggestedStarRefBotsContext.Item] = []
        init(engine: TelegramEngine, peerId: PeerId, demo: Bool) {
            (suggested, connected) = (Dictionary(uniqueKeysWithValues: Self.sorts.map { ($0.0, engine.peers.suggestedStarRefBots(id: peerId, sortMode: $0.1)) }), demo ? nil : engine.peers.connectedStarRefBots(id: peerId))
        }
    }
    private struct Weak { weak var store: Store? }
    private static var stores: [String: Weak] = [:]; private let context: any AccountContextProtocol; private var avatars: (any LoomPeerAvatarSource)?
    init?(_ arguments: LoomScreenArguments) { if let context = arguments.context { self.context = context } else { return nil } }
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("affiliate") { self }; (avatars, screen.images) = { ($0, $0) }(LoomPeerAvatars.make(account: context.account, fallback: screen.images)) }
    private static func id(_ text: String) -> PeerId? { Int64(text).map { PeerId($0) } }
    private static func number<T: BinaryInteger>(_ value: T?, _ missing: Value = .null) -> Value { value.map { .int(Int($0)) } ?? missing }
    private static func months(_ value: Int32?) -> Value { number(value, .int(Int(Int32.max))) }
    private static func amount(_ value: StarsAmount?) -> Value { .record(["whole": number(value?.value, 0), "nanos": number(value?.nanos, 0)]) }
    private func key(_ id: PeerId, demo: Bool) -> String { "\(context.account.peerId.toInt64())|\(id.toInt64())|\(demo)" }
    private func store(_ id: PeerId) -> Store? { Self.stores[key(id, demo: false)]?.store ?? Self.stores[key(id, demo: true)]?.store }
    private func record(_ peer: EnginePeer) -> Value { peer.loomRecord(account: context.account.peerId) }
    private func bot(_ peer: EnginePeer) -> Value {
        guard case var .record(fields) = record(peer) else { return .null }
        if case let .user(user) = peer, let count = user.subscriberCount { fields["monthlyUsers"] = Self.number(count) }
        return .record(fields)
    }
    private func show(_ peers: [EnginePeer]) { avatars?.update(peers.map { $0._asPeer() }) }
    private var visibility: Signal<HiddenChatsVisibility, NoError> { HiddenChatsContext.context(for: context.account).visibility }
    private func shown(_ id: PeerId) -> Signal<Bool, NoError> { id == context.account.peerId ? .single(true) : visibility |> map { $0.isVisible(id) } |> distinctUntilChanged }
    private func whenVisible(_ id: PeerId, otherwise: @escaping () -> Void = {}, _ perform: @escaping () -> Void) {
        _ = (shown(id) |> take(1) |> deliverOnMainQueue).start(next: { $0 ? perform() : otherwise() })
    }
    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let engine = context.engine; var id = context.account.peerId, kept: Store?, values: Signal<Value, NoError>
        switch request.fields {
        case let .affiliatePrograms(text, demo):
            guard let peer = Self.id(text) else { return {} }
            let key = key(peer, demo: demo), store = Self.stores[key]?.store ?? Store(engine: engine, peerId: peer, demo: demo)
            Self.stores = Self.stores.filter { $0.value.store != nil }
            (Self.stores[key], kept, id, values) = (Weak(store: store), store, peer, programs(store))
        case let .affiliateProgram(text, botText):
            guard let peer = Self.id(text), let botId = Self.id(botText) else { return {} }
            (id, values) = (peer, program(peer, bot: botId))
        case let .starRefProgram(text):
            guard let peer = Self.id(text) else { return {} }
            (id, values) = (peer, engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.StarRefProgram(id: peer)) |> map { program in
                ["program": program.map { ["commission": Self.number($0.commissionPermille), "months": Self.number($0.durationMonths), "endDate": Self.number($0.endDate)] } ?? .null]
            })
        case .affiliateTargets:
            values = engine.peers.getPossibleStarRefBotTargets() |> deliverOnMainQueue |> map { [weak self] peers in
                self?.show(peers); return .list(peers.compactMap { self?.record($0) })
            }
        default: return {}
        }
        let disposable = (shown(id) |> mapToSignal { $0 ? values : .single(.null) } |> distinctUntilChanged |> deliverOnMainQueue).start(next: update)
        return { [kept] in disposable.dispose(); _ = kept }
    }
    private func programs(_ store: Store) -> Signal<Value, NoError> {
        let connected: Signal<[EngineConnectedStarRefBotsContext.Item], NoError> = store.connected.map { $0.state |> map { $0.items } } ?? .single([])
        let suggested = Store.sorts.compactMap { sort in store.suggested[sort.0].map { $0.state |> map { (sort.0, $0) } } }
        return combineLatest(connected, combineLatest(suggested), visibility) |> deliverOnMainQueue |> map { [weak self] connected, suggested, visibility -> Value in
            guard let self else { return .null }
            store.items = suggested.flatMap { $0.1.items }; show(connected.map(\.peer) + store.items.map(\.peer))
            var lists: [String: Value] = [:], more: [String: Value] = [:]
            for (sort, state) in suggested {
                lists[sort] = .list(state.items.map { .record(["bot": self.bot($0.peer), "commission": Self.number($0.program.commissionPermille), "months": Self.months($0.program.durationMonths), "revenue": Self.amount($0.program.dailyRevenuePerUser)]) })
                more[sort] = .bool(state.nextOffset != nil)
            }
            let joined = connected.filter { visibility.isVisible($0.peer.id) }.map { Value.record(["bot": self.bot($0.peer), "commission": Self.number($0.commissionPermille), "months": Self.months($0.durationMonths), "url": .string($0.url), "participants": Self.number($0.participants)]) }
            return ["connected": .list(joined), "suggested": .record(LoomRecord(lists)), "more": .record(LoomRecord(more))]
        }
    }
    private func program(_ id: PeerId, bot botId: PeerId) -> Signal<Value, NoError> {
        let data = context.engine.data, listed = store(id)?.items.first { $0.peer.id == botId }
        let program: Signal<TelegramStarRefProgram?, NoError> = listed.map { .single($0.program) } ?? data.get(TelegramEngine.EngineData.Item.Peer.StarRefProgram(id: botId))
        return combineLatest(program, data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: botId), TelegramEngine.EngineData.Item.Peer.Peer(id: id))) |> deliverOnMainQueue |> mapToSignal { [weak self] program, peers -> Signal<Value, NoError> in
            guard let self, let program, let bot = listed?.peer ?? peers.0 else { return .complete() }
            show([bot] + [peers.1].compactMap { $0 })
            return .single(["bot": self.bot(bot), "peer": peers.1.map { self.record($0) } ?? .null, "commission": Self.number(program.commissionPermille), "months": Self.months(program.durationMonths), "revenue": Self.amount(program.dailyRevenuePerUser)])
        }
    }
    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        switch request.fields {
        case let .moreAffiliatePrograms(text, sort): if let id = Self.id(text) { whenVisible(id) { [self] in store(id)?.suggested[sort]?.loadMore() } }
        case let .leaveAffiliateProgram(text, url): if let id = Self.id(text) { whenVisible(id) { [self] in Self.stores[key(id, demo: false)]?.store?.connected?.remove(url: url) } }
        case let .setStarRefProgram(text, commission, months):
            guard let id = Self.id(text) else { return }; let program = commission.map { (commissionPermille: Int32(clamping: $0), durationMonths: months.map { Int32(clamping: $0) }) }
            whenVisible(id) { [engine = context.engine] in _ = engine.peers.updateStarRefProgram(id: id, program: program).startStandalone() }
        default: break
        }
    }
    func write(_ request: LoomWriteRequest, call: LoomCall) {
        guard case let .connectAffiliate(text, botText) = request.fields, let id = Self.id(text), let botId = Self.id(botText) else { return call.fail("invalid") }
        call.waiveTimeout(); whenVisible(id, otherwise: { call.fail("hidden") }) { [engine = context.engine] in
            call.onCancel((engine.peers.connectStarRefBot(id: id, botId: botId) |> take(1) |> deliverOnMainQueue).start(next: { item in
                call.reply(.record(["url": .string(item.url), "participants": Self.number(item.participants), "commission": Self.number(item.commissionPermille), "months": Self.months(item.durationMonths)]))
            }, error: { _ in call.fail("failed") }).dispose)
        }
    }
}
