@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientModerationTests: XCTestCase {
    private let club = ClientSampleChannels.club.id

    private func flyer(_ number: Int) -> String { String(ClientSampleChannels.flyers[number].id.toInt64()) }

    private func change(_ sample: SampleApp, _ edit: @escaping (Transaction) -> Void) { _ = first(sample.account.postbox.transaction { edit($0) }) }

    private func channel(_ sample: SampleApp, _ id: PeerId) -> (peer: TelegramChannel?, data: CachedChannelData?) {
        first(sample.account.postbox.transaction { ($0.getPeer(id) as? TelegramChannel, $0.getPeerCachedData(peerId: id) as? CachedChannelData) }) ?? (nil, nil)
    }

    private func open(_ id: PeerId, _ sample: SampleApp? = nil) throws -> (SampleApp, Screen) {
        let sample = try sample ?? SampleApp(self, opensSettings: false)
        try sample.settle("chats") { !sample.chats.isEmpty }
        sample.app.main?.pages.openEditor("peer.permissions", ["peerId": .string(String(id.toInt64()))])
        try sample.settle("permissions") { sample.title == "Permissions" && sample.page?.value("data").fields?["ready"] == true }
        return (sample, try XCTUnwrap(sample.page))
    }

    private func pick(_ sample: SampleApp, _ number: Int) throws {
        let person = flyer(number)
        try sample.settle("members") { sample.sheet == "Members" && sample.app.screens["modal"]?.value("list").fields?["items"]?.asList?.contains { $0.fields?["peerId"]?.asString == person } == true }
        _ = sample.app.screens["modal"]?.send("open", [.string(flyer(number))])
    }

    private func exceptions(_ page: Screen) -> [String] { page.value("data").fields?["exceptions"]?.asList?.compactMap { $0.fields?["id"]?.asString } ?? [] }

    private func flags(_ page: Screen, _ person: String) -> Int? {
        page.value("data").fields?["exceptions"]?.asList?.first { $0.fields?["id"]?.asString == person }?.fields?["banFlags"]?.asInt
    }

    func testOnlyAdminsWhoMayRestrictOpenThePermissions() {
        let own = SamplePeers.id(1)
        func group(_ role: TelegramGroupRole) -> TelegramGroup {
            TelegramGroup(id: SamplePeers.id(3, Namespaces.Peer.CloudGroup), title: "", photo: [], participantCount: 2, role: role, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
        }
        let admin = TelegramGroupRole.admin(TelegramChatAdminRights(rights: []), rank: nil)
        XCTAssertEqual([group(.member), group(admin), group(.creator(rank: nil))].map { ClientRights($0, account: own).restricts }, [false, true, true])
        let channels = [SamplePeers.channel(1, nil), SamplePeers.channel(1, [.canChangeInfo]), SamplePeers.channel(1, [.canBanUsers]), SamplePeers.channel(1, nil, owner: true), SamplePeers.channel(1, .all, owner: true, broadcast: true), SamplePeers.channel(1, [.canBanUsers], .left)]
        XCTAssertEqual(channels.map { ClientRights($0, account: own).restricts }, [false, false, true, true, false, false])
    }

    func testOnlyEditableAdminsCanBeRestricted() {
        let own = SamplePeers.id(1), other = SamplePeers.id(2), person = SamplePeers.id(3)
        func member(_ admin: ChannelParticipantAdminInfo?) -> ChannelParticipant { .member(id: person, invitedAt: 0, adminInfo: admin, banInfo: nil, rank: nil, subscriptionUntilDate: nil) }
        func admin(_ promoter: PeerId, _ editable: Bool) -> ChannelParticipantAdminInfo { ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: []), promotedBy: promoter, canBeEditedByAccountPeer: editable) }
        let people: [ChannelParticipant] = [member(nil), member(admin(own, false)), member(admin(other, true)), member(admin(other, false)), .creator(id: person, adminInfo: nil, rank: nil)]
        XCTAssertEqual(people.map { ClientModeration.isDemotable($0, by: own) }, [true, true, true, false, false])
    }

    func testTheEditPageLinksToThePermissions() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.settle("chats") { !sample.chats.isEmpty }
        sample.app.main?.pages.edit(ClientSampleChannels.club)
        try sample.settle("edit page") { sample.shows("Permissions") }
        XCTAssertTrue(sample.shows("13/15"))
        XCTAssertEqual(sample.page?.value("info"), true)
        try sample.tap("Permissions")
        try sample.settle("permissions") { sample.title == "Permissions" }
    }

    func testTheAppsOwnRulesDecideWhoSeesTheRow() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.settle("chats") { !sample.chats.isEmpty }
        func offers(_ peer: TelegramChannel) throws -> [Value] {
            change(sample) { transaction in
                transaction.updatePeersInternal([peer]) { $1 }
                transaction.updatePeerCachedData(peerIds: [peer.id]) { _, _ in CachedChannelData() }
            }
            sample.app.main?.pages.edit(peer)
            let page = try XCTUnwrap(sample.page)
            sample.draw(20)
            return [.bool(page.value("permissions") != .null), page.value("info")]
        }
        XCTAssertEqual(try offers(SamplePeers.channel(71, [.canBanUsers], banned: .banChangeInfo)), [true, false])
        XCTAssertEqual(try offers(SamplePeers.channel(72, [.canChangeInfo])), [false, true])
        XCTAssertEqual(try offers(SamplePeers.channel(73, nil, owner: true)), [true, true])
        XCTAssertEqual(try offers(SamplePeers.channel(74, nil, owner: true, broadcast: true)), [false, true])
    }

    func testAPermissionAndAKindOfMediaAreSaved() throws {
        let (sample, page) = try open(club)
        let sendText = TelegramChatBannedRightsFlags.banSendText, polls = TelegramChatBannedRightsFlags.banSendPolls
        _ = page.send("toggleRight", [.int(Int(sendText.rawValue))])
        try sample.settle("saved text") { channel(sample, club).peer?.defaultBannedRights?.flags.contains(sendText) == true }
        _ = page.send("toggleRight", [.int(Int(sendText.rawValue))])
        try sample.settle("restored text") { channel(sample, club).peer?.defaultBannedRights?.flags.contains(sendText) == false }
        _ = page.send("toggleRight", [.int(Int(polls.rawValue))])
        try sample.settle("saved polls") { channel(sample, club).peer?.defaultBannedRights?.flags.contains(polls) == true }
        let saved = try XCTUnwrap(channel(sample, club).peer?.defaultBannedRights?.flags)
        XCTAssertFalse(saved.contains(.banSendPhotos))
        XCTAssertTrue(saved.isSuperset(of: [.banChangeInfo, .banPinMessages]))
        XCTAssertTrue(sample.dialog.isEmpty)
    }

    func testAPublicGroupExplainsItsLockedPermissions() throws {
        let sample = try SampleApp(self, opensSettings: false), club = club
        change(sample) { transaction in if let channel = transaction.getPeer(club) as? TelegramChannel { transaction.updatePeersInternal([channel.withUpdatedAddressName("kites")]) { $1 } } }
        let (_, page) = try open(club, sample)
        _ = page.send("requestPermission", [.int(Int(TelegramChatBannedRightsFlags.banPinMessages.rawValue)), false])
        try sample.settle("explanation") { !sample.dialog.isEmpty }
        XCTAssertEqual(sample.dialog, "This permission is not available in public groups.")
    }

    func testSlowModeIsSaved() throws {
        let (sample, page) = try open(club)
        _ = page.send("select", ["slowMode", 3])
        try sample.settle("slow mode") { page.value("data").fields?["slowMode"] == 60 && page.value("slowBusy") == false }
        XCTAssertEqual(channel(sample, club).data?.slowModeTimeout, 60)
        XCTAssertEqual(page.value("upgrading"), false)
    }

    func testAnExceptionIsAddedChangedAndRemoved() throws {
        let (sample, page) = try open(club), photos = Int(TelegramChatBannedRightsFlags.banSendPhotos.rawValue), person = flyer(12)
        try sample.settle("exceptions") { exceptions(page) == [flyer(20), flyer(21)] }
        _ = page.send("open", ["addException"])
        try pick(sample, 12)
        try sample.settle("exception") { sample.sheet == "Exception" }
        let added = try XCTUnwrap(sample.app.screens["modal"])
        try sample.settle("rights") { added.value("member") != .null && added.value("chat") != .null }
        _ = added.send("toggleRight", [.int(photos), false])
        _ = added.send("durationPicked", [86400])
        let start = Int(Date().timeIntervalSince1970)
        _ = sample.app.window?.emitted?("modalPrimary", [])
        try sample.settle("added") { exceptions(page) == [person, flyer(20), flyer(21)] }
        XCTAssertEqual(flags(page, person).map { $0 & photos }, photos)
        let until = page.value("data").fields?["exceptions"]?.asList?.first?.fields?["ban"]?.fields?["until"]?.asInt
        XCTAssertEqual(Double(until ?? 0), Double(start + 86400), accuracy: 120)

        _ = page.send("open", [.string(person)])
        try sample.settle("the same exception") { sample.sheet == "Exception" && sample.app.screens["modal"]?.value("author") != .null }
        _ = sample.app.screens["modal"]?.send("open", ["delete"])
        try sample.settle("removed") { exceptions(page) == [flyer(20), flyer(21)] }
        XCTAssertEqual(channel(sample, club).data?.participantsSummary.kickedCount, 3)
    }

    func testAnAdminWhoCannotBeDemotedIsRefused() throws {
        let (sample, page) = try open(club)
        _ = page.send("open", ["addException"])
        try pick(sample, 0)
        try sample.settle("refusal") { sample.dialog.hasPrefix("You can't ban this user") }
        XCTAssertEqual(page.value("editingMember"), .null)
    }

    func testRemovedUsersAreListedAddedAndUnblocked() throws {
        let (sample, permissions) = try open(club)
        _ = permissions.send("open", ["kicked"])
        try sample.settle("removed users") { sample.title == "Removed Users" && sample.page?.value("data").fields?["peers"]?.asList?.count == 3 }
        let page = try XCTUnwrap(sample.page), last = String(ClientSample.people[1].peer.id.toInt64())
        func people() -> [String] { page.value("data").fields?["peers"]?.asList?.compactMap { $0.fields?["id"]?.asString } ?? [] }
        XCTAssertTrue(sample.shows("Edit"))
        _ = page.send("unban", [.string(last)])
        try sample.settle("unblocked") { people().count == 2 }
        XCTAssertFalse(people().contains(last))
        XCTAssertEqual(channel(sample, club).data?.participantsSummary.kickedCount, 2)
        _ = page.send("add", [])
        try sample.settle("members") { sample.sheet == "Members" && sample.shows("Kite Flyer 13") }
        try sample.tap("modal-close")
        try sample.settle("nobody picked") { page.value("busy").asList?.isEmpty == true }
        _ = page.send("add", [])
        try pick(sample, 12)
        try sample.settle("banned") { people().contains(flyer(12)) }
    }

    func testABasicGroupIsUpgradedAndThePagesGoOnInTheNewChat() throws {
        let sample = try SampleApp(self, opensSettings: false), trip = ClientSample.trip
        change(sample) { transaction in
            guard let old = transaction.getPeer(trip) as? TelegramGroup else { return }
            let owned = TelegramGroup(id: trip, title: old.title, photo: [], participantCount: 5, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: TelegramChatBannedRights(flags: [.banChangeInfo], untilDate: .max), migrationReference: nil, creationDate: 0, version: 2)
            transaction.updatePeersInternal([owned]) { $1 }
        }
        let (_, page) = try open(trip, sample), upgraded = ClientSampleChannels.upgraded(TelegramGroup(id: trip, title: "", photo: [], participantCount: 0, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)).id
        XCTAssertEqual(page.value("data").fields?["kind"], "group")
        _ = page.send("select", ["slowMode", 1])
        try sample.settle("new chat") { sample.history?.place.peerId == upgraded }
        try sample.settle("new page") { sample.page !== page && sample.page?.value("data").fields?["slowMode"] == 10 }
        XCTAssertEqual(sample.title, "Permissions")
        XCTAssertEqual(channel(sample, upgraded).peer?.defaultBannedRights?.flags, [.banChangeInfo])
    }

    private final class Refusing: ClientModerators {
        var pages: [Int] = [], isFailing = false, isWaiting = false, cancelled = 0
        let people: [RenderedChannelParticipant]
        let error: ConvertGroupToSupergroupError

        init(_ error: ConvertGroupToSupergroupError = .generic, people: Int = 0) {
            self.error = error
            self.people = ClientSampleChannels.flyers.prefix(people).map { peer in
                let ban = ChannelParticipantBannedInfo(rights: TelegramChatBannedRights(flags: [.banSendText], untilDate: .max), restrictedBy: peer.id, timestamp: 0, isMember: true)
                return RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: nil, banInfo: ban, rank: nil, subscriptionUntilDate: nil), peer: EnginePeer(peer))
            }
        }

        func participants(_ id: PeerId, _ list: ClientBanList, after offset: Int, limit: Int) -> Signal<[RenderedChannelParticipant]?, NoError> {
            pages.append(offset)
            guard !isWaiting else { return Signal { [self] _ in ActionDisposable { cancelled += 1 } } }
            return .single(isFailing ? nil : Array(people.dropFirst(offset).prefix(limit)))
        }

        func members(_ id: PeerId, matching text: String) -> Signal<[RenderedChannelParticipant], NoError> { .single([]) }
        func setDefaults(_ rights: TelegramChatBannedRights, in id: PeerId) -> Signal<Never, NoError> { .complete() }
        func setBoosts(_ count: Int32, in id: PeerId) -> Signal<Never, NoError> { .complete() }
        func setPrice(_ stars: StarsAmount?, in id: PeerId) -> Signal<Never, NoError> { .complete() }
        func setSlowMode(_ seconds: Int32, in id: PeerId) -> Signal<Void, ConvertGroupToSupergroupError> { .fail(error) }
        func restrict(_ person: PeerId, _ rights: TelegramChatBannedRights, in id: PeerId) -> Signal<RenderedChannelParticipant?, ConvertGroupToSupergroupError> { .fail(error) }
        func upgrade(_ id: PeerId) -> Signal<PeerId, ConvertGroupToSupergroupError> { .fail(error) }
    }

    private func refusing(_ moderators: Refusing) throws -> (SampleApp, Screen) {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.settle("chats") { !sample.chats.isEmpty }
        sample.app.main?.pages.account.moderate(with: moderators)
        return try open(club, sample)
    }

    func testARefusedPermissionGoesBackAndSaysSo() throws {
        let (sample, page) = try refusing(Refusing())
        let before = channel(sample, club).peer?.defaultBannedRights?.flags
        _ = page.send("toggleRight", [.int(Int(TelegramChatBannedRightsFlags.banSendText.rawValue))])
        try sample.settle("refusal") { !sample.dialog.isEmpty }
        XCTAssertEqual(page.value("modifiedFlags"), .null)
        XCTAssertEqual(channel(sample, club).peer?.defaultBannedRights?.flags, before)
    }

    func testRefusedSlowModeAndUnblockingShowTheAppsTexts() throws {
        let (sample, page) = try refusing(Refusing(.tooManyChannels, people: 1))
        _ = page.send("select", ["slowMode", 2])
        try sample.settle("too many channels") { sample.dialog.hasPrefix("Sorry, you are a member of too many groups") }
        XCTAssertEqual([page.value("slowShown"), page.value("upgrading")], [.null, false])
        try sample.tap("dialog-ok")
        _ = page.send("open", ["kicked"])
        try sample.settle("removed users") { sample.page?.value("data").fields?["peers"]?.asList?.count == 1 }
        _ = sample.page?.send("unban", [.string(flyer(0))])
        try sample.settle("refusal") { !sample.dialog.isEmpty }
        XCTAssertEqual(sample.page?.value("data").fields?["peers"]?.asList?.count, 1)
    }

    func testExceptionsArePagedPastTheFirstHundred() throws {
        let moderators = Refusing(people: 150), (sample, page) = try refusing(moderators)
        try sample.settle("first page") { exceptions(page).count == 100 }
        XCTAssertEqual(moderators.pages, [0])
        _ = page.send("loadMore", ["exceptions"])
        try sample.settle("second page") { exceptions(page).count == 150 && page.value("restricted").fields?["loading"] == false }
        XCTAssertEqual(Array(moderators.pages.prefix(2)), [0, 100])
        XCTAssertEqual(Set(exceptions(page)).count, 150)
    }

    private func reopen(_ sample: SampleApp) throws {
        sample.app.main?.pages.back()
        try sample.settle("closed") { sample.page == nil }
        _ = try open(club, sample)
    }

    func testAFailedRequestKeepsTheExceptions() throws {
        let moderators = Refusing(people: 150), sample = try refusing(moderators).0
        func shown() -> Int { sample.page.map { exceptions($0).count } ?? 0 }
        func isIdle() -> Bool { sample.page?.value("restricted").fields?["loading"] == false }
        try sample.settle("first page") { shown() == 100 }
        moderators.isFailing = true
        _ = sample.page?.send("loadMore", ["exceptions"])
        try sample.settle("refused page") { moderators.pages.contains(100) && isIdle() }
        XCTAssertEqual(shown(), 100)
        let asked = moderators.pages.count
        try reopen(sample)
        try sample.settle("refused again") { moderators.pages.count > asked && isIdle() }
        XCTAssertEqual(shown(), 100)
        moderators.isFailing = false
        try reopen(sample)
        _ = sample.page?.send("loadMore", ["exceptions"])
        try sample.settle("both pages") { shown() == 150 }
    }

    func testClosingThePageDuringARequestLeavesItUsable() throws {
        let moderators = Refusing(people: 3)
        moderators.isWaiting = true
        let sample = try refusing(moderators).0
        XCTAssertEqual(moderators.pages, [0])
        moderators.isWaiting = false
        try reopen(sample)
        try sample.settle("exceptions") { sample.page.map { exceptions($0).count } == 3 }
        XCTAssertEqual(sample.page?.value("restricted").fields?["loading"], false)
        XCTAssertEqual(moderators.cancelled, 1)
    }
}
