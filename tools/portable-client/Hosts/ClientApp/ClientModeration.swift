import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

enum ClientBanList: Hashable {
    case restricted, banned, found(String)
}

protocol ClientModerators: AnyObject {
    func participants(_ id: PeerId, _ list: ClientBanList, after offset: Int, limit: Int) -> Signal<[RenderedChannelParticipant]?, NoError>
    func members(_ id: PeerId, matching text: String) -> Signal<[RenderedChannelParticipant], NoError>
    func setDefaults(_ rights: TelegramChatBannedRights, in id: PeerId) -> Signal<Never, NoError>
    func setBoosts(_ count: Int32, in id: PeerId) -> Signal<Never, NoError>
    func setPrice(_ stars: StarsAmount?, in id: PeerId) -> Signal<Never, NoError>
    func setSlowMode(_ seconds: Int32, in id: PeerId) -> Signal<Void, ConvertGroupToSupergroupError>
    func restrict(_ person: PeerId, _ rights: TelegramChatBannedRights, in id: PeerId) -> Signal<RenderedChannelParticipant?, ConvertGroupToSupergroupError>
    func upgrade(_ id: PeerId) -> Signal<PeerId, ConvertGroupToSupergroupError>
}

final class ClientEngineModerators: ClientModerators {
    private let peers: TelegramEngine.Peers

    init(_ engine: TelegramEngine) { peers = engine.peers }

    func participants(_ id: PeerId, _ list: ClientBanList, after offset: Int, limit: Int) -> Signal<[RenderedChannelParticipant]?, NoError> {
        func page(_ category: ChannelMembersCategory) -> Signal<[RenderedChannelParticipant]?, NoError> {
            peers.channelMembers(peerId: id, category: category, offset: Int32(clamping: offset), limit: Int32(clamping: limit))
        }
        switch list {
        case .restricted: return page(.restricted(.all))
        case .banned: return page(.banned(.all))
        case let .found(text): return combineLatest(page(.restricted(.search(text))), page(.banned(.search(text)))) |> map { restricted, banned in restricted.flatMap { known in banned.map { known + $0 } } } |> delay(0.2, queue: .mainQueue())
        }
    }

    func members(_ id: PeerId, matching text: String) -> Signal<[RenderedChannelParticipant], NoError> {
        peers.channelMembers(peerId: id, category: .recent(text.isEmpty ? .all : .search(text)), limit: 200) |> map { $0 ?? [] }
    }

    func setDefaults(_ rights: TelegramChatBannedRights, in id: PeerId) -> Signal<Never, NoError> { peers.updateDefaultChannelMemberBannedRights(peerId: id, rights: rights) }

    func setBoosts(_ count: Int32, in id: PeerId) -> Signal<Never, NoError> { peers.updateChannelBoostsToUnlockRestrictions(peerId: id, boosts: count) }

    func setPrice(_ stars: StarsAmount?, in id: PeerId) -> Signal<Never, NoError> { peers.updateChannelPaidMessagesStars(peerId: id, stars: stars, broadcastMessagesAllowed: false) |> ignoreValues }

    func setSlowMode(_ seconds: Int32, in id: PeerId) -> Signal<Void, ConvertGroupToSupergroupError> { peers.updateChannelSlowModeInteractively(peerId: id, timeout: seconds) |> mapError { _ in .generic } }

    func restrict(_ person: PeerId, _ rights: TelegramChatBannedRights, in id: PeerId) -> Signal<RenderedChannelParticipant?, ConvertGroupToSupergroupError> {
        peers.removeChannelMember(peerId: id, memberId: person, rights: rights) |> map { $0.1 } |> mapError { _ in .generic }
    }

    func upgrade(_ id: PeerId) -> Signal<PeerId, ConvertGroupToSupergroupError> { peers.convertGroupToSupergroup(peerId: id) }
}

final class ClientModeration {
    private struct Key: Hashable {
        let id: PeerId
        let list: ClientBanList
    }

    private final class Roster {
        var participants: [RenderedChannelParticipant] = []
        var isLoading = false
        var hasMore = true
        var limit = 0
        var watchers = 0
        let loading = MetaDisposable()
        let page = Promise<LoomAppDataRecords.MemberPage>()

        deinit { loading.dispose() }

        func publish() { page.set(.single((participants, isLoading, hasMore))) }
    }

    static let pageSize = 100
    private let engine: TelegramEngine
    private let account: Account
    private let peers: ClientPeers
    private let moderators: ClientModerators
    private let labels: ClientLabels
    private let records: LoomAppDataRecords
    private let avatars: ClientAvatars
    private var rosters: [Key: Roster] = [:]
    private var defaults: [PeerId: TelegramChatBannedRights] = [:]
    let management = MetaDisposable()
    var ask: (ClientDialog) -> Void = { _ in }

    init(_ account: Account, engine: TelegramEngine, peers: ClientPeers, moderators: ClientModerators, labels: ClientLabels, avatars: ClientAvatars) {
        (self.account, self.engine, self.peers, self.moderators, self.labels, self.avatars) = (account, engine, peers, moderators, labels, avatars)
        records = LoomAppDataRecords(accountPeerId: account.peerId, avatarName: { "peer:\($0.toInt64())" })
    }

    deinit { management.dispose() }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<LoomAppDataUpdate, NoError>? {
        func peer(_ id: String, _ value: (PeerId) -> Signal<Value, NoError>) -> Signal<LoomAppDataUpdate, NoError>? {
            LoomAppDataRecords.peerId(id).map { value($0) |> map { LoomAppDataUpdate($0) } }
        }
        switch fields {
        case let .moderation(id): return peer(id) { LoomAppDataRecords.moderation($0, engine: engine) }
        case let .permissions(id): return peer(id) { engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) |> map { LoomAppDataRecords.permissions($0) } |> distinctUntilChanged }
        case let .restricted(id, limit): return peer(id) { members($0, .restricted, limit) }
        case let .banned(id, query, limit): return peer(id) { members($0, query.isEmpty ? .banned : .found(query), limit) }
        case .timeDifference: return .single(LoomAppDataUpdate(.int(Int(account.network.globalTimeDifference))))
        default: return nil
        }
    }

    private func members(_ id: PeerId, _ list: ClientBanList, _ limit: Int) -> Signal<Value, NoError> {
        guard id.namespace == Namespaces.Peer.CloudChannel else { return .single(records.banned(([], false, false), limit: limit, visible: { _ in true })) }
        let key = Key(id: id, list: list)
        return Signal { [weak self] subscriber in
            guard let self else { return EmptyDisposable }
            let roster = self.rosters[key] ?? Roster()
            self.rosters[key] = roster
            let isOpening = roster.watchers == 0 && limit <= Self.pageSize
            roster.watchers += 1
            roster.limit = limit
            self.load(key, roster, restarts: isOpening)
            let watching = roster.page.get().start(next: { [weak self] page in
                guard let self else { return }
                for item in page.participants { _ = self.avatars.name(item.peer._asPeer()) }
                subscriber.putNext(self.records.banned(page, limit: limit, visible: { _ in true }))
            })
            return ActionDisposable { [weak self] in
                watching.dispose()
                roster.watchers -= 1
                if roster.watchers == 0, case .found = list { self?.rosters[key] = nil }
            }
        } |> runOn(.mainQueue())
    }

    private func load(_ key: Key, _ roster: Roster, restarts: Bool = false) {
        guard restarts || !roster.isLoading && roster.hasMore && roster.participants.count < roster.limit else { return }
        roster.isLoading = true
        roster.publish()
        let request = moderators.participants(key.id, key.list, after: restarts ? 0 : roster.participants.count, limit: Self.pageSize)
        roster.loading.set((request |> deliverOnMainQueue).start(next: { [weak self, weak roster] found in
            guard let self, let roster else { return }
            guard let found else {
                roster.isLoading = false
                return roster.publish()
            }
            let known = restarts ? [] : roster.participants, ids = Set(known.map(\.peer.id)), fresh = found.filter { !ids.contains($0.peer.id) }
            roster.participants = known + fresh
            roster.isLoading = false
            roster.hasMore = !fresh.isEmpty
            if case .found = key.list { roster.hasMore = false }
            roster.publish()
            self.load(key, roster)
        }))
    }

    private func apply(_ changed: RenderedChannelParticipant?, _ person: PeerId, in id: PeerId) {
        var ban: ChannelParticipantBannedInfo?
        if case let .member(_, _, _, info, _, _)? = changed?.participant { ban = info }
        let list: ClientBanList? = ban.map { $0.rights.flags.contains(.banReadMessages) ? .banned : .restricted }
        for (key, roster) in rosters where key.id == id {
            var isFound = false
            if case .found = key.list { isFound = true }
            let index = roster.participants.firstIndex { $0.peer.id == person }
            if let changed, let list, isFound ? index != nil : key.list == list {
                if let index { roster.participants[index] = changed } else { roster.participants.insert(changed, at: 0) }
            } else if let index {
                roster.participants.remove(at: index)
            }
            roster.publish()
        }
    }

    func perform(_ fields: LoomActionRequest.Fields, _ call: LoomCall) -> Bool {
        switch fields {
        case let .setDefaultRights(id, flags): if let id = LoomAppDataRecords.peerId(id) { setDefaults(TelegramChatBannedRights(flags: .init(rawValue: Int32(clamping: flags)), untilDate: .max), in: id, call.origin as? Screen) }
        case let .setBoostsToUnrestrict(id, count): if let id = LoomAppDataRecords.peerId(id) { let _ = moderators.setBoosts(Int32(clamping: count ?? 0), in: id).start() }
        case let .setPaidMessagePrice(id, stars): if let id = LoomAppDataRecords.peerId(id) { let _ = moderators.setPrice(stars.map { StarsAmount(value: Int64($0), nanos: 0) }, in: id).start() }
        default: return false
        }
        return true
    }

    private func setDefaults(_ rights: TelegramChatBannedRights, in id: PeerId, _ screen: Screen?) {
        func current() -> Signal<TelegramChatBannedRights?, NoError> {
            account.postbox.transaction { transaction in
                let peer = transaction.getPeer(id)
                return (peer as? TelegramChannel)?.defaultBannedRights ?? (peer as? TelegramGroup)?.defaultBannedRights
            }
        }
        defaults[id] = rights
        let sending = moderators.setDefaults(rights, in: id) |> map { _ -> TelegramChatBannedRights? in }
        let _ = (current() |> mapToSignal { before in sending |> then(current()) |> map { (before, $0) } } |> deliverOnMainQueue).start(next: { [weak self, weak screen] before, after in
            guard let self, self.defaults[id] == rights else { return }
            self.defaults[id] = nil
            guard before?.flags == after?.flags, after?.flags != rights.flags else { return }
            screen?.show(["modifiedFlags": .null])
            self.ask(ClientDialog(text: self.labels.text("UnknownError"), single: true))
        })
    }

    func write(_ fields: LoomWriteRequest.Fields, _ call: LoomCall) -> Bool {
        switch fields {
        case let .setSlowMode(id, seconds):
            guard let id = LoomAppDataRecords.peerId(id) else { return refuse(call) }
            upgrade(id, call) { [moderators] in moderators.setSlowMode(Int32(clamping: seconds), in: $0) }
        case let .setMemberRights(id, person, flags, until):
            guard let id = LoomAppDataRecords.peerId(id), let person = LoomAppDataRecords.peerId(person) else { return refuse(call) }
            let rights = TelegramChatBannedRights(flags: .init(rawValue: Int32(clamping: flags)), untilDate: Int32(clamping: until))
            upgrade(id, call) { [weak self] in self?.restrict(person, rights, in: $0) ?? .complete() }
        case let .setBanned(id, person, isBanned):
            guard let id = LoomAppDataRecords.peerId(id), let person = LoomAppDataRecords.peerId(person) else { return refuse(call) }
            let rights = isBanned ? TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max) : TelegramChatBannedRights(flags: [], untilDate: 0)
            call.waiveTimeout()
            let _ = (restrict(person, rights, in: id) |> deliverOnMainQueue).start(error: { _ in call.fail("failed") }, completed: { call.reply() })
        case let .addMember(id, person):
            guard let id = LoomAppDataRecords.peerId(id), let person = LoomAppDataRecords.peerId(person) else { return refuse(call) }
            add(person, to: id, call)
        default: return false
        }
        return true
    }

    private func refuse(_ call: LoomCall) -> Bool {
        call.fail("failed")
        return true
    }

    private func upgrade(_ id: PeerId, _ call: LoomCall, _ operation: @escaping (PeerId) -> Signal<Void, ConvertGroupToSupergroupError>) {
        call.waiveTimeout()
        let change = LoomAppDataRecords.upgrading(id, convert: moderators.upgrade, operation)
        let _ = (change |> deliverOnMainQueue).start(next: { call.reply($0.map { .peerKey($0) } ?? .null) }, error: { call.fail($0 == .tooManyChannels ? "tooManyChannels" : "failed") }, completed: { call.reply() })
    }

    private func restrict(_ person: PeerId, _ rights: TelegramChatBannedRights, in id: PeerId) -> Signal<Void, ConvertGroupToSupergroupError> {
        moderators.restrict(person, rights, in: id) |> deliverOnMainQueue |> map { [weak self] in self?.apply($0, person, in: id) }
    }

    private func add(_ person: PeerId, to id: PeerId, _ call: LoomCall) {
        call.waiveTimeout()
        let known = account.postbox.transaction { ($0.getPeer(id), $0.getPeer(person)) } |> deliverOnMainQueue
        let _ = known.start(next: { [weak self] group, user in
            guard let self, let group else { return call.fail("failed") }
            let _ = (self.peers.add(person, to: group) |> deliverOnMainQueue).start(error: { [weak self] failure in
                if let self { self.ask(failure.dialog(self.labels, name: self.labels.person(user))) }
                call.fail("cancelled")
            }, completed: { [weak self] in
                self?.apply(nil, person, in: id)
                call.reply()
            })
        })
    }

    func members(_ id: PeerId, matching text: String) -> Signal<[RenderedChannelParticipant], NoError> {
        guard id.namespace == Namespaces.Peer.CloudGroup else { return moderators.members(id, matching: text) }
        let labels = labels
        return account.postbox.transaction { transaction in
            let listed = (transaction.getPeerCachedData(peerId: id) as? CachedGroupData)?.participants?.participants ?? []
            return listed.compactMap { item in
                guard let peer = transaction.getPeer(item.peerId), text.isEmpty || labels.person(peer).lowercased().contains(text) else { return nil }
                let presences = transaction.getPeerPresence(peerId: peer.id).map { [peer.id: $0] } ?? [:]
                return RenderedChannelParticipant(participant: Self.participant(item), peer: EnginePeer(peer), presences: presences)
            }
        }
    }

    private static func participant(_ item: GroupParticipant) -> ChannelParticipant {
        switch item {
        case let .creator(id, rank): return .creator(id: id, adminInfo: nil, rank: rank)
        case let .admin(id, inviter, date, rank):
            return .member(id: id, invitedAt: date, adminInfo: ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: .internal_groupSpecific), promotedBy: inviter, canBeEditedByAccountPeer: false), banInfo: nil, rank: rank, subscriptionUntilDate: nil)
        case let .member(id, _, date, rank): return .member(id: id, invitedAt: date, adminInfo: nil, banInfo: nil, rank: rank, subscriptionUntilDate: nil)
        }
    }

    static func isDemotable(_ participant: ChannelParticipant, by account: PeerId) -> Bool {
        guard case let .member(_, _, admin, _, _, _) = participant else { return false }
        return admin.map { $0.canBeEditedByAccountPeer || $0.promotedBy == account } ?? true
    }
}

extension ClientRights {
    static func facts(_ view: PeerView, account: PeerId) -> Value {
        guard let peer = peerViewMainPeer(view) else { return .null }
        let rights = ClientRights(peer, account: account), group = peer as? TelegramGroup, channel = peer as? TelegramChannel
        var isCreator = channel?.flags.contains(.isCreator) == true, admin = channel?.adminRights
        switch group?.role {
        case .creator?: isCreator = true
        case let .admin(rights, _)?: admin = rights
        case .member?, nil: break
        }
        let defaults = group?.defaultBannedRights ?? channel?.defaultBannedRights
        return ["editing": true, "basic": .bool(group != nil), "cached": .bool(view.cachedData != nil), "creator": .bool(isCreator), "admin": .bool(admin != nil), "adminCanChangeInfo": .bool(admin?.rights.contains(.canChangeInfo) == true),
                "changeInfo": .bool(rights.editsInfo), "banMembers": .bool(rights.restricts), "gigagroup": .bool(channel?.flags.contains(.isGigagroup) == true), "public": .bool(peer.addressName != nil), "displayTitle": "", "member": true,
                "requests": 0, "basicMemberCount": 0, "memberCount": 0, "collections": 0, "participants": false, "loaded": false,
                "permissions": defaults.map { rights in .list(internal_allPossibleGroupPermissionList.map { .bool(!rights.flags.contains($0.0)) }) } ?? .null]
    }
}

extension ClientPages {
    func followManagement(_ id: PeerId) {
        guard let page = page, let structure = make("peer.info.structure") else { return }
        let own = account.account.peerId
        account.moderation.management.set((account.account.viewTracker.peerView(id, updateData: true) |> deliverOnMainQueue).start(next: { [weak page] view in
            guard let page, structure.send("groupProfile", [ClientRights.facts(view, account: own)]), let plan = structure.value("result").fields else { return }
            let isOffered = ["actions", "admin"].contains { plan[$0]?.asList?.contains("permissions") == true }
            page.show(["info": .bool(plan["fields"]?.asList?.contains("title") == true), "permissions": isOffered ? plan["roles"]?.fields?["permissions"] ?? .null : .null])
        }))
    }

    func connectModeration(_ libraries: LoomLibraries) {
        func text(_ arguments: [Value], _ index: Int) -> String { arguments.indices.contains(index) ? arguments[index].asString ?? "" : "" }
        func state(_ arguments: [Value]) -> [String: Value] { arguments.count > 1 ? arguments[1].fields?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:] : [:] }
        libraries.implementAction("ui.open") { [weak self] arguments, _ in
            guard let self else { return }
            guard text(arguments, 0) == "channel.inactive" else { return self.openEditor(text(arguments, 0), state(arguments)) }
            self.ask(ClientDialog(text: self.labels.text(state(arguments)["reason"]?.asString ?? ""), single: true))
        }
        libraries.implementAction("ui.modal") { [weak self] arguments, call in
            guard let self, text(arguments, 0) == "peer.restricted" else { return self?.unavailable() ?? () }
            guard let screen = self.make("peer.restricted", state(arguments).merging(["reference": .int(Int(Date().timeIntervalSince1970))]) { $1 }, extend: { [weak self] in self?.connectRestriction($0) }) else { return }
            self.show(screen, button: "Modal.Apply", size: CGSize(width: 350, height: 560), cancelled: { call.send(text(arguments, 2), [.null]) }) { call.send(text(arguments, 2), [$0]) }
        }
        libraries.implementAction("ui.pickMember") { [weak self] arguments, call in
            guard let self, let id = LoomAppDataRecords.peerId(text(arguments, 1)) else { return }
            let restricts = text(arguments, 3) == "restrict"
            self.pickModerated(id, title: text(arguments, 2)) { picked in
                let ban = LoomAppDataRecords.ban(picked?.participant, visible: { _ in true })
                call.send(text(arguments, 0), [picked.map { .peerKey($0.peer.id) } ?? .null] + (restricts ? [ban] : []))
            }
        }
        libraries.implementAction("navigate.upgradedChat") { [weak self] arguments, _ in
            guard let self, let id = LoomAppDataRecords.peerId(text(arguments, 0)) else { return }
            self.clear()
            self.enter(id)
            self.openEditor(text(arguments, 1), ["peerId": .peerKey(id)])
        }
    }

    private func connectRestriction(_ libraries: LoomLibraries) {
        libraries.implementAction("ui.pickDate") { [weak self] arguments, call in
            guard arguments.count > 3, let event = arguments[0].asString, let start = arguments[1].asDouble else { return }
            self?.pickMoment(from: start, title: arguments[2].asString ?? "", button: arguments[3].asString ?? "") { call.send(event, [$0]) }
        }
    }

    private func pickMoment(from start: Double, title: String, button: String, _ done: @escaping (Value) -> Void) {
        let screen = make("app.date_picker", ["mode": "date", "start": .double(start)]) { [weak self] libraries in
            libraries.implementSource("peers.peer") { _, _, emit in
                emit(.null)
                return {}
            }
            libraries.implementAction("ui.pickDay") { arguments, call in
                guard arguments.count > 2, let event = arguments[0].asString else { return }
                self?.pickDay(["initialDate": arguments[2], "now": .int(Int(Date().timeIntervalSince1970)), "onlyFuture": true]) { if $0 != .null { call.send(event, [$0]) } }
            }
        }
        guard let screen else { return }
        show(screen, title: title, button: button, size: CGSize(width: 330, height: 200), isAbove: true) { if let date = $0.fields?["date"]?.asInt { done(.int(date)) } }
    }

    private func pickModerated(_ id: PeerId, title: String, _ done: @escaping (RenderedChannelParticipant?) -> Void) {
        let moderation = account.moderation, own = account.account.peerId
        var found: [PeerId: RenderedChannelParticipant] = [:]
        let source: (String) -> Signal<[ClientMemberPicker.Person], NoError> = { text in
            let members = moderation.members(id, matching: text) |> deliverOnMainQueue
            return (text.isEmpty ? members : members |> delay(0.2, queue: .mainQueue())) |> map { members in
                for member in members { found[member.peer.id] = member }
                return members.filter { $0.peer.id != own }.map { ClientMemberPicker.Person(peer: $0.peer._asPeer(), presence: $0.presences[$0.peer.id] as? TelegramUserPresence, isEnabled: true) }
            }
        }
        pickMember(title, excluding: [], members: source, cancelled: { done(nil) }) { [weak self] person in
            guard let self, let member = found[person.id] else { return done(nil) }
            guard ClientModeration.isDemotable(member.participant, by: own) else {
                self.ask(ClientDialog(text: self.labels.text("Channel.Blacklist.DemoteAdminError"), single: true))
                return done(nil)
            }
            done(member)
        }
    }
}
