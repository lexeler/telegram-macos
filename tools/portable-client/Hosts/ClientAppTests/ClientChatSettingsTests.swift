@testable import ClientApp
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientChatSettingsTests: SampleProfileTests {
    private final class Refusing: LoomChatSettingsRequests {
        var upgrade: Signal<PeerId, ConvertGroupToSupergroupError> = .never()
        var link: Signal<Bool, ChannelDiscussionGroupError> = .never()
        var history: Signal<Void, ChannelHistoryAvailabilityError> = .never()
        var reactions: Signal<Never, UpdatePeerAllowedReactionsError> = .never()
        var groups: [Peer] = []
        var asked: [String] = []

        func discussionCandidates() -> Signal<[Peer], NoError> { .single(groups) }

        func upgradeGroup(_ id: PeerId) -> Signal<PeerId, ConvertGroupToSupergroupError> {
            asked.append("upgrade")
            return upgrade
        }

        func setHistoryVisible(_ id: PeerId, _ isVisible: Bool) -> Signal<Void, ChannelHistoryAvailabilityError> {
            asked.append("history \(id.id._internalGetInt64Value()) \(isVisible)")
            return history
        }

        func setDiscussion(_ channel: PeerId, _ group: PeerId?) -> Signal<Bool, ChannelDiscussionGroupError> {
            asked.append("link \(channel.id._internalGetInt64Value()) \(group.map { String($0.id._internalGetInt64Value()) } ?? "-")")
            return link
        }

        func setReactions(_ id: PeerId, _ settings: PeerReactionSettings) -> Signal<Never, UpdatePeerAllowedReactionsError> {
            asked.append("reactions")
            return reactions
        }
    }

    private let club = ClientSampleChannels.club.id, diary = ClientSampleChannels.diary.id, talk = ClientSampleChatSettings.talk.id

    private func store(_ run: SampleProfile, _ peers: [Peer], _ data: [PeerId: CachedPeerData]) {
        var isStored = false
        let _ = (run.account.postbox.transaction { transaction in
            transaction.updatePeersInternal(peers) { $1 }
            transaction.updatePeerCachedData(peerIds: Set(data.keys)) { id, _ in data[id] }
        } |> deliverOnMainQueue).start(completed: { isStored = true })
        XCTAssertTrue(run.wait { isStored })
    }

    private func cached(_ run: SampleProfile, _ id: PeerId) -> CachedChannelData? {
        var data: CachedChannelData?, isRead = false
        let _ = (run.account.postbox.transaction { $0.getPeerCachedData(peerId: id) as? CachedChannelData } |> deliverOnMainQueue).start(next: { (data, isRead) = ($0, true) })
        XCTAssertTrue(run.wait { isRead })
        return data
    }

    private func linked(_ run: SampleProfile, _ id: PeerId) -> PeerId? {
        guard case let .known(other)? = cached(run, id)?.linkedDiscussionPeerId else { return nil }
        return other
    }

    private func reactions(_ run: SampleProfile, _ id: PeerId) -> PeerAllowedReactions? { cached(run, id)?.reactionSettings.knownValue?.allowedReactions }

    private func channel(_ flags: CachedChannelFlags = [], linked: PeerId? = nil) -> CachedChannelData { ClientSampleChatSettings.fresh.withUpdatedFlags(flags).withUpdatedLinkedDiscussionPeerId(.known(linked)) }

    private func edit(_ run: SampleProfile, _ id: PeerId) throws -> Screen {
        let profile = try run.open(id)
        XCTAssertTrue(run.wait { profile.value("bar") != .null })
        try run.act("Navigation.Edit")
        XCTAssertTrue(run.wait { run.page !== profile && run.page?.value("data") != .null })
        return try XCTUnwrap(run.page)
    }

    private func follow(_ run: SampleProfile, _ editor: Screen, _ row: String, _ slot: String) throws -> Screen {
        XCTAssertTrue(run.wait { self.row(editor, row) != nil }, row)
        try run.tap(row)
        XCTAssertTrue(run.wait { run.page !== editor && run.page.map { $0.value(slot) != .null } == true }, slot)
        return try XCTUnwrap(run.page)
    }

    private func settings(_ editor: Screen) -> [[String: Value]] { editor.value("chat").fields?["administration"]?.asList?.compactMap(\.fields) ?? [] }

    private func rows(_ editor: Screen) -> [String] { settings(editor).compactMap { $0["key"]?.asString } }

    private func row(_ editor: Screen, _ key: String) -> [String: Value]? { settings(editor).first { $0["key"]?.asString == key } }

    private func offered(_ run: SampleProfile, _ peer: Peer, _ data: CachedPeerData, with others: [Peer] = []) -> [String] {
        store(run, [peer] + others, [peer.id: data])
        var rows: [[String: Value]]?
        let reading = (run.account.postbox.peerView(id: peer.id) |> deliverOnMainQueue).start(next: { rows = ClientStructure($0, run.labels)?.rows(editing: true).compactMap(\.fields) })
        XCTAssertTrue(run.wait { rows != nil })
        reading.dispose()
        return (rows ?? []).flatMap { [$0["key"]?.asString, $0["footer"]?.asString.map { _ in "footer" }].compactMap { $0 } }
    }

    func testTheRowsAreThoseOfTheMacApp() throws {
        let run = try sample(), other = SamplePeers.channel(301, [.canChangeInfo], broadcast: true), data = channel()
        func group(_ role: TelegramGroupRole, banned: TelegramChatBannedRightsFlags = []) -> TelegramGroup {
            TelegramGroup(id: SamplePeers.id(302, Namespaces.Peer.CloudGroup), title: "Group", photo: [], participantCount: 1, role: role, membership: .Member, flags: [], defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: 0), migrationReference: nil, creationDate: 0, version: 1)
        }
        XCTAssertEqual(offered(run, SamplePeers.channel(303, [.canChangeInfo, .canBanUsers]), data), ["reactions", "preHistory"])
        XCTAssertEqual(offered(run, SamplePeers.channel(304, [.canChangeInfo]), data), ["reactions"])
        XCTAssertEqual(offered(run, SamplePeers.channel(305, [.canBanUsers], banned: .banChangeInfo), data), ["preHistory"])
        XCTAssertEqual(offered(run, SamplePeers.channel(306, [.canChangeInfo, .canBanUsers]).withUpdatedAddressName("made_up_group"), data), ["reactions"])
        XCTAssertEqual(offered(run, SamplePeers.channel(307, [.canChangeInfo, .canBanUsers]), channel(linked: other.id), with: [other]), ["reactions", "linkedChannel"])
        XCTAssertEqual(offered(run, SamplePeers.channel(308, nil), data), [])
        XCTAssertEqual(offered(run, SamplePeers.channel(309, [.canChangeInfo], broadcast: true), data), ["discussion", "footer"])
        XCTAssertEqual(offered(run, SamplePeers.channel(310, [.canPostMessages], broadcast: true), data), [])
        XCTAssertEqual(offered(run, group(.creator(rank: nil)), CachedGroupData()), ["reactions", "preHistory"])
        XCTAssertEqual(offered(run, group(.admin(TelegramChatAdminRights(rights: [.canChangeInfo]), rank: nil)), CachedGroupData()), ["reactions"])
        XCTAssertEqual(offered(run, group(.member), CachedGroupData()), [])
        XCTAssertEqual(row(try edit(run, club), "reactions")?["section"], row(try edit(run, club), "preHistory")?["section"])
    }

    func testAnAdminWhoOnlyBansFindsTheHistoryAndNoNameField() throws {
        let run = try sample(), group = SamplePeers.channel(320, [.canBanUsers], banned: .banChangeInfo)
        store(run, [group], [group.id: channel()])
        let editor = try edit(run, group.id)
        XCTAssertEqual(rows(editor), ["preHistory"])
        XCTAssertEqual(editor.value("chat").fields?["editsInfo"], false)
        XCTAssertTrue(run.wait { run.shows("preHistory") })
        var fields: [String] = []
        editor.root.forEachDescendant { if ["title", "about"].contains($0.style.id) { fields.append($0.style.id) } }
        XCTAssertEqual(fields, [])
    }

    func testTheHistoryForNewMembersIsSaved() throws {
        let run = try sample()
        store(run, [], [club: channel()])
        let editor = try edit(run, club)
        XCTAssertEqual(row(editor, "preHistory")?["title"]?.asString, run.labels.text("PeerInfo.PreHistory"))
        XCTAssertEqual(row(editor, "preHistory")?["context"]?.asString, run.labels.text("PeerInfo.PreHistory.Hidden"))
        let page = try follow(run, editor, "preHistory", "history")
        XCTAssertEqual(run.shown("page")?["title"]?.asString, run.labels.text("PeerInfo.PreHistory"))
        XCTAssertEqual(run.button, ["title": .string(run.labels.text("Navigation.Done")), "enabled": true, "loading": false])
        try run.tap("visible")
        XCTAssertTrue(run.wait { page.value("selection") == true })
        try run.act()
        XCTAssertTrue(run.wait { run.page === editor && self.row(editor, "preHistory")?["context"]?.asString == run.labels.text("PeerInfo.PreHistory.Visible") })
        XCTAssertEqual(cached(run, club)?.flags.contains(.preHistoryEnabled), true)
        let again = try follow(run, editor, "preHistory", "history")
        again.send("open", ["hidden"])
        try run.act()
        XCTAssertTrue(run.wait { run.page === editor && self.row(editor, "preHistory")?["context"]?.asString == run.labels.text("PeerInfo.PreHistory.Hidden") })
    }

    func testARefusedHistoryKeepsThePageAndTheChoice() throws {
        let run = try sample(), refusing = Refusing()
        store(run, [], [club: channel()])
        let page = try follow(run, try edit(run, club), "preHistory", "history")
        refusing.history = .fail(.generic)
        run.backend?.chatSettings = ClientChatSettings(run.account, requests: refusing, reactions: .single(nil))
        page.send("open", ["visible"])
        try run.act()
        XCTAssertTrue(run.wait { refusing.asked == ["history 9 true"] && page.value("saving") == false })
        XCTAssertTrue(run.page === page)
        XCTAssertEqual([page.value("selection"), run.button["loading"], run.button["enabled"]], [true, false, true])
    }

    func testABasicGroupIsUpgradedAndTheNewOneOpens() throws {
        let run = try sample(), group = ClientSampleChatSettings.basic(330, "Kite Repairs")
        store(run, [group], [group.id: CachedGroupData()])
        let editor = try edit(run, group.id), page = try follow(run, editor, "preHistory", "history")
        var opened: [PeerId] = []
        run.pages?.chat = { opened.append($0) }
        XCTAssertEqual(page.value("group"), true)
        page.send("open", ["visible"])
        try run.act()
        XCTAssertTrue(run.wait { !opened.isEmpty })
        let made = try XCTUnwrap(opened.first)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(made.namespace, Namespaces.Peer.CloudChannel)
        XCTAssertEqual(cached(run, made)?.flags.contains(.preHistoryEnabled), true)
        XCTAssertTrue(run.wait { run.page?.value("person").fields?["title"] == "Kite Repairs" })
        XCTAssertEqual((run.peer(group.id) as? TelegramGroup)?.migrationReference?.peerId, made)
    }

    func testAnUpgradeBeyondTheLimitSaysWhy() throws {
        let run = try sample(), group = ClientSampleChatSettings.basic(331, "Kite Repairs"), refusing = Refusing()
        store(run, [group], [group.id: CachedGroupData()])
        let editor = try edit(run, group.id), page = try follow(run, editor, "preHistory", "history")
        refusing.upgrade = .fail(.tooManyChannels)
        run.backend?.chatSettings = ClientChatSettings(run.account, requests: refusing, reactions: .single(nil))
        page.send("open", ["visible"])
        try run.act()
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("Upgrade.ChannelsTooMuch"))
        XCTAssertTrue(run.page === page)
        XCTAssertEqual(refusing.asked, ["upgrade"])
    }

    private func ask(_ run: SampleProfile, _ page: Screen, _ group: PeerId, _ answer: String) throws {
        XCTAssertTrue(run.wait { page.value("groups").asList?.contains { $0.fields?["id"]?.asString == String(group.toInt64()) } == true })
        page.send("open", [.string(String(group.toInt64()))])
        XCTAssertTrue(run.wait { run.modal != nil })
        XCTAssertEqual(run.shown("modal")?["button"]?.asString, run.labels.text("Discussion.Set.Modal.OK"))
        try run.tap(answer)
        XCTAssertTrue(run.wait { run.modal == nil })
    }

    private func discussion(_ run: SampleProfile) throws -> (editor: Screen, page: Screen) {
        store(run, [], [diary: channel(), club: channel()])
        let editor = try edit(run, diary)
        return (editor, try follow(run, editor, "discussion", "linked"))
    }

    func testAGroupIsLinkedAndUnlinkedAfterAsking() throws {
        let run = try sample(), (editor, page) = try discussion(run)
        XCTAssertEqual(row(editor, "discussion")?["detail"]?.asString, run.labels.text("PeerInfo.Discussion.Add"))
        XCTAssertEqual(run.shown("page")?["title"]?.asString, run.labels.text("DiscussionController.Channel.Title"))
        XCTAssertEqual(run.button, [:])
        try ask(run, page, talk, "modal-close")
        XCTAssertFalse(run.wait(0.6) { self.linked(run, self.diary) != nil })
        try ask(run, page, talk, "modal-primary")
        XCTAssertTrue(run.wait { page.value("linked").fields?["id"]?.asString == String(self.talk.toInt64()) && page.value("updating") == false })
        XCTAssertEqual([linked(run, diary), linked(run, talk)], [talk, diary])
        XCTAssertEqual(row(editor, "discussion")?["detail"]?.asString, "Cloud Talk")
        try run.tap("unlink")
        XCTAssertEqual(try run.dialog("cancel")["text"], run.labels.text("DiscussionController.Confrim.UnlinkGroup"))
        XCTAssertEqual(linked(run, diary), talk)
        try run.tap("unlink")
        _ = try run.dialog()
        XCTAssertTrue(run.wait { page.value("linked").fields?["id"] == "" })
        XCTAssertEqual([linked(run, diary), linked(run, talk)], [nil, nil])
    }

    func testAGroupWithAHiddenHistoryIsLinkedOnlyAfterTheWarning() throws {
        let run = try sample(), (_, page) = try discussion(run)
        try ask(run, page, club, "modal-primary")
        XCTAssertEqual(try run.dialog("cancel")["text"], run.labels.text("DiscussionController.Error.PreHistory"))
        XCTAssertNil(linked(run, diary))
        XCTAssertEqual(cached(run, club)?.flags.contains(.preHistoryEnabled), false)
        try ask(run, page, club, "modal-primary")
        XCTAssertEqual(try run.dialog()["ok"], run.labels.text("DiscussionController.Error.OK"))
        XCTAssertTrue(run.wait { page.value("linked").fields?["id"]?.asString == String(self.club.toInt64()) })
        XCTAssertEqual(cached(run, club)?.flags.contains(.preHistoryEnabled), true)
        XCTAssertEqual(rows(try edit(run, club)), ["reactions", "linkedChannel"])
    }

    func testABasicGroupIsUpgradedBeforeItIsLinked() throws {
        let run = try sample(), (_, page) = try discussion(run)
        try ask(run, page, ClientSampleChatSettings.tape.id, "modal-primary")
        XCTAssertTrue(run.wait { page.value("linked").fields?["id"]?.asString?.isEmpty == false })
        XCTAssertEqual(linked(run, diary)?.namespace, Namespaces.Peer.CloudChannel)
        XCTAssertEqual(page.value("linkedPeers").asList?.first?.fields?["title"], "String and Tape")
    }

    func testARefusedLinkChangesNothingAndSaysWhy() throws {
        let run = try sample(), refusing = Refusing(), (_, page) = try discussion(run)
        XCTAssertTrue(run.wait { page.value("groups").asList?.isEmpty == false })
        run.backend?.chatSettings = ClientChatSettings(run.account, requests: refusing, reactions: .single(nil))
        for (error, text) in [(.hasNotPermissions, "Channel.Error.DontHavePermissions"), (.generic, "UnknownError")] as [(ChannelDiscussionGroupError, String)] {
            refusing.link = .fail(error)
            try ask(run, page, talk, "modal-primary")
            XCTAssertEqual(try run.dialog()["text"], run.labels.text(text))
            XCTAssertEqual([page.value("updating"), page.value("linking")], [false, ""])
        }
        XCTAssertEqual(refusing.asked, ["link 10 31", "link 10 31"])
    }

    func testTheReactionsOfAGroupAreChosenAndSaved() throws {
        let run = try sample()
        store(run, [], [club: channel()])
        let editor = try edit(run, club)
        XCTAssertEqual(row(editor, "reactions")?["detail"]?.asString, run.labels.text("PeerInfo.Reactions.All"))
        let page = try follow(run, editor, "reactions", "catalog")
        XCTAssertTrue(run.wait { run.button["title"]?.asString == run.labels.text("Modal.Save") && run.button["enabled"] == true })
        try run.tap("some")
        XCTAssertTrue(run.wait { page.value("draft").fields?["selected"]?.asList?.count == 2 })
        try run.tap("🔥")
        try run.act("Modal.Save")
        XCTAssertTrue(run.wait { run.page === editor && self.row(editor, "reactions")?["detail"] == "3/7" })
        XCTAssertEqual(reactions(run, club), .limited([.builtin("👍"), .builtin("👎"), .builtin("🔥")]))
        let again = try follow(run, editor, "reactions", "catalog")
        XCTAssertEqual(again.value("allowed").fields?["chat"], "some")
        XCTAssertEqual(again.value("allowed").fields?["ids"]?.asList, ["👍", "👎", "🔥"])
        try run.tap("none")
        try run.act("Modal.Save")
        XCTAssertTrue(run.wait { run.page === editor && self.row(editor, "reactions")?["detail"]?.asString == run.labels.text("PeerInfo.Reactions.Disabled") })
        XCTAssertEqual(reactions(run, club), .empty)
        XCTAssertEqual(try follow(run, editor, "reactions", "catalog").value("allowed").fields?["chat"], "none")
    }

    func testRefusedReactionsKeepThePageAndTwoPressesSaveOnce() throws {
        let run = try sample(), refusing = Refusing()
        store(run, [], [club: channel()])
        let editor = try edit(run, club), page = try follow(run, editor, "reactions", "catalog")
        run.backend?.chatSettings = ClientChatSettings(run.account, requests: refusing, reactions: .single(nil))
        let answer = ValuePipe<UpdatePeerAllowedReactionsError>()
        refusing.reactions = answer.signal() |> castError(UpdatePeerAllowedReactionsError.self) |> mapToSignal { .fail($0) }
        try run.tap("none")
        try run.act("Modal.Save")
        XCTAssertTrue(run.wait { run.button["loading"] == true })
        try run.act("Modal.Save")
        XCTAssertEqual(refusing.asked, ["reactions"])
        answer.putNext(.generic)
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("UnknownError"))
        XCTAssertTrue(run.page === page)
        XCTAssertEqual(page.value("draft").fields?["chat"], "none")
        XCTAssertEqual(reactions(run, club), .all)
    }

    func testTheReactionsOpenOnlyOnceTheyAreKnown() throws {
        let run = try sample()
        store(run, [], [club: CachedChannelData()])
        let editor = try edit(run, club)
        editor.send("open", ["reactions"])
        XCTAssertFalse(run.wait(0.4) { run.page !== editor })
        store(run, [], [club: channel().withUpdatedReactionSettings(.known(PeerReactionSettings(allowedReactions: .empty, maxReactionCount: nil, starsAllowed: nil)))])
        XCTAssertEqual(try follow(run, editor, "reactions", "catalog").value("allowed").fields?["chat"], "none")
    }

    func testAnAllowedCustomEmojiIsShownAndCanBeRemoved() throws {
        let run = try sample(), custom = MessageReaction.Reaction.custom(ClientSample.emoji)
        store(run, [], [club: channel().withUpdatedReactionSettings(.known(PeerReactionSettings(allowedReactions: .limited([.builtin("👍"), custom]), maxReactionCount: nil, starsAllowed: nil)))])
        let editor = try edit(run, club), page = try follow(run, editor, "reactions", "catalog"), id = ClientReactions.id(custom)
        XCTAssertTrue(run.wait { run.shows(id) && run.shows("🔥") })
        XCTAssertEqual(page.value("allowed").fields?["ids"]?.asList, ["👍", .string(id)])
        try run.tap(id)
        try run.act("Modal.Save")
        XCTAssertTrue(run.wait { run.page === editor && self.reactions(run, self.club) == .limited([.builtin("👍")]) })
    }

    func testAnAnswerAfterThePageIsClosedLeavesTheEditPageOpen() throws {
        let run = try sample(), saving = Refusing(), saved = ValuePipe<Void>()
        store(run, [], [club: channel(), diary: channel()])
        let group = try edit(run, club)
        group.send("open", ["reactions"])
        group.send("open", ["reactions"])
        XCTAssertTrue(run.wait { run.page !== group && run.page.map { $0.value("catalog") != .null } == true })
        let page = try XCTUnwrap(run.page)
        saving.reactions = saved.signal() |> take(1) |> castError(UpdatePeerAllowedReactionsError.self) |> ignoreValues
        run.backend?.chatSettings = ClientChatSettings(run.account, requests: saving, reactions: .single(nil))
        try run.tap("none")
        try run.act("Modal.Save")
        XCTAssertTrue(run.wait { page.value("saving") == true && saving.asked == ["reactions"] })
        try run.tap("page-close")
        XCTAssertTrue(run.wait { run.page === group })
        saved.putNext(())
        page.send("open", ["all"])
        XCTAssertFalse(run.wait(0.4) { run.page !== group || run.shown("dialog") != nil })

        let editor = try edit(run, diary), list = try follow(run, editor, "discussion", "linked"), linked = ValuePipe<Bool>()
        XCTAssertTrue(run.wait { list.value("groups").asList?.isEmpty == false })
        saving.link = linked.signal() |> castError(ChannelDiscussionGroupError.self)
        run.backend?.chatSettings = ClientChatSettings(run.account, requests: saving, reactions: .single(nil))
        try ask(run, list, talk, "modal-primary")
        XCTAssertTrue(run.wait { list.value("updating") == true })
        try run.tap("page-close")
        XCTAssertTrue(run.wait { run.page === editor })
        linked.putNext(true)
        XCTAssertFalse(run.wait(0.4) { run.page !== editor || run.shown("dialog") != nil })
    }

    func testTheSharedRulesOfALink() {
        let requests = Refusing(), channel = SamplePeers.id(1, Namespaces.Peer.CloudChannel), group = SamplePeers.id(2, Namespaces.Peer.CloudChannel), basic = SamplePeers.id(3, Namespaces.Peer.CloudGroup)
        func link(_ group: PeerId?, showsHistory: Bool = false) -> String {
            requests.asked = []
            var answer = "", failure: LoomAppDataChatSettings.LinkFailure?
            let _ = LoomAppDataChatSettings.link(channel, to: group, showsHistory: showsHistory, requests).start(next: { answer = "\($0)" }, error: { failure = $0 })
            return (requests.asked + [failure.map { $0.reason + " " + ($0.group.map { String($0.id._internalGetInt64Value()) } ?? "-") } ?? answer]).joined(separator: ", ")
        }
        requests.link = .single(true)
        requests.history = .single(())
        requests.upgrade = .single(group)
        XCTAssertEqual([link(nil), link(group), link(group, showsHistory: true), link(basic)], ["link 1 -, true", "link 1 2, true", "history 2 true, link 1 2, true", "upgrade, link 1 2, true"])
        requests.link = .fail(.groupHistoryIsCurrentlyPrivate)
        XCTAssertEqual([link(group), link(basic)], ["link 1 2, privateHistory 2", "upgrade, link 1 2, privateHistory 2"])
        requests.link = .fail(.hasNotPermissions)
        XCTAssertEqual(link(nil), "link 1 -, noPermission -")
        requests.history = .fail(.hasNotPermissions)
        requests.upgrade = .fail(.tooManyChannels)
        XCTAssertEqual([link(group, showsHistory: true), link(basic)], ["history 2 true, noPermission 2", "upgrade, channelLimit 3"])
    }

    func testTheSharedRulesOfReactions() {
        let some = LoomAppDataChatSettings.reactions(LoomRecord(["allowed": [["builtin": "👍"], ["custom": "77"], ["stars": true], "?"], "maxReactionCount": 5, "starsAllowed": false]))
        XCTAssertEqual(some, PeerReactionSettings(allowedReactions: .limited([.builtin("👍"), .custom(77), .stars]), maxReactionCount: 5, starsAllowed: false))
        XCTAssertEqual(LoomAppDataChatSettings.reactions(LoomRecord(["allowed": "all"])), PeerReactionSettings(allowedReactions: .all, maxReactionCount: nil, starsAllowed: nil))
        XCTAssertEqual(LoomAppDataChatSettings.reactions(LoomRecord(["allowed": "empty"]))?.allowedReactions, .empty)
        XCTAssertNil(LoomAppDataChatSettings.reactions(LoomRecord(["allowed": "some"])))
    }
}
