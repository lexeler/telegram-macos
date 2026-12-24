@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientEventLogTests: SampleProfileTests {
    private final class Logs: ClientEventLogs {
        final class Feed: ClientEventLogFeed {
            let filter: ChannelAdminEventLogFilter
            let page = Promise(ClientEventLogPage())
            private(set) var asked = 0

            init(_ filter: ChannelAdminEventLogFilter) { self.filter = filter }

            var pages: Signal<ClientEventLogPage, NoError> { page.get() }
            func more() { asked += 1 }
        }

        private(set) var feeds: [Feed] = []
        var people: [RenderedChannelParticipant]? = []

        func feed(_ id: PeerId, _ filter: ChannelAdminEventLogFilter) -> ClientEventLogFeed {
            let made = Feed(filter)
            feeds.append(made)
            return made
        }

        func admins(_ id: PeerId) -> Signal<[RenderedChannelParticipant]?, NoError> { .single(people) }
        func show(_ items: [AdminLogItem], more: Bool = false) { feeds.last?.page.set(.single(ClientEventLogPage(items: items, hasMore: more, isLoaded: true))) }
    }

    private let club = ClientSampleChannels.club, diary = ClientSampleChannels.diary, actor = ClientSampleChannels.flyers[1], other = ClientSampleChannels.flyers[2]

    private func message(_ text: String, by author: Peer? = nil, id: Int32 = 1, _ media: [Media] = [], attributes: [MessageAttribute] = [], flags: MessageFlags = [.Incoming]) -> Message {
        let author = author ?? other
        var peers = SimpleDictionary<PeerId, Peer>()
        for peer in [author, club] as [Peer] { peers[peer.id] = peer }
        return Message(stableId: 0, stableVersion: 0, id: MessageId(peerId: club.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000, flags: flags,
                       tags: [], globalTags: [], localTags: [], customTags: [MemoryBuffer(data: Data([1]))], forwardInfo: nil, author: author, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: SimpleDictionary(),
                       associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func item(_ id: Int64, _ action: AdminLogEventAction, by author: Peer? = nil) -> AdminLogItem {
        let author = author ?? actor
        return AdminLogItem(id: id, stableId: UInt32(id), date: 1_700_000_100 + Int32(id), peerId: author.id, action: action, peers: Dictionary(uniqueKeysWithValues: ([actor, other, club] as [Peer]).map { ($0.id, $0) }).merging([author.id: author]) { $1 })
    }

    private func deletion(_ id: Int64, _ text: String, by author: Peer? = nil) -> AdminLogItem { item(id, .deleteMessage(message(text, id: Int32(id))), by: author) }

    private func open(_ run: SampleProfile, _ peer: Peer? = nil) throws -> (screen: Screen, logs: Logs) {
        let logs = Logs()
        _ = try run.open(club.id)
        run.pages?.openEventLog(peer ?? club, logs)
        XCTAssertTrue(run.wait { !logs.feeds.isEmpty })
        return (try XCTUnwrap(run.page), logs)
    }

    private func ids(_ screen: Screen) -> [String] { screen.value("plan").asList?.compactMap { $0.fields?["id"]?.asString } ?? [] }

    private func texts(_ screen: Screen?) -> [String] {
        var found: [String] = []
        screen?.root.forEachDescendant { if !$0.style.text.isEmpty { found.append($0.style.text) } }
        return found
    }

    private func data(_ screen: Screen, _ id: String) -> [String: Value] {
        let rows = screen.value("rows").asList ?? [], index = screen.value("messages").asList?.firstIndex(of: .string(id)) ?? 0
        XCTAssertTrue(rows.indices.contains(index))
        return rows[index].fields?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:]
    }

    private func administration(_ screen: Screen, _ slot: String) -> [String] { screen.value(slot).fields?["administration"]?.asList?.compactMap { $0.fields?["title"]?.asString } ?? [] }

    func testTheEntryIsWhereTheMacHasIt() throws {
        let run = try sample(), title = run.labels.text("PeerInfo.RecentActions")
        for (id, inProfile) in [(club.id, false), (diary.id, true)] {
            let profile = try run.open(id)
            XCTAssertTrue(run.wait { profile.value("bar") != .null })
            XCTAssertEqual(administration(profile, "person"), inProfile ? [title] : [])
            try run.act("Navigation.Edit")
            XCTAssertTrue(run.wait { run.page !== profile && run.page.map { self.administration($0, "chat") } == [title] })
        }
        for id in [SamplePeers.id(7, Namespaces.Peer.CloudGroup), SamplePeers.id(8, Namespaces.Peer.CloudChannel)] {
            let profile = try run.open(id)
            XCTAssertTrue(run.wait { profile.value("person") != .null })
            XCTAssertEqual(administration(profile, "person"), [])
        }
    }

    func testAnAdminWhoCannotChangeTheInfoStillReachesTheLog() throws {
        let run = try sample(), id = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(77)), channel = SamplePeers.channel(77, [.canDeleteMessages], banned: [.banChangeInfo])
        let _ = run.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([channel]) { $1 }
            transaction.updatePeerCachedData(peerIds: [id]) { _, _ in CachedChannelData() }
        }.start()
        XCTAssertTrue(run.wait { run.peer(id) != nil })
        let profile = try run.open(id)
        XCTAssertTrue(run.wait { profile.value("bar") != .null })
        try run.act("Navigation.Edit")
        XCTAssertTrue(run.wait { run.page !== profile && run.page?.value("data") != .null })
        let editor = try XCTUnwrap(run.page)
        XCTAssertEqual(editor.value("chat").fields?["editsInfo"], false)
        XCTAssertTrue(run.wait { self.texts(editor).contains(run.labels.text("PeerInfo.RecentActions")) })
        XCTAssertFalse(texts(editor).contains(run.labels.text("PeerInfo.SetAboutDescription")))
        editor.send("open", ["recentActions"])
        XCTAssertTrue(run.wait { run.page?.value("plan").asList?.isEmpty == false })
    }

    func testDeletionsInARowAreOneAndUnfoldAcrossPages() throws {
        let run = try sample(), (screen, logs) = try open(run)
        logs.show([deletion(4, "four"), deletion(5, "five"), item(6, .participantJoin, by: other)], more: true)
        XCTAssertTrue(run.wait { self.ids(screen) == ["service-5", "message-4", "more-5", "service-6"] })
        XCTAssertTrue(run.wait { logs.feeds.first?.asked == 1 })
        logs.show([item(1, .participantLeave, by: other), deletion(2, "two"), deletion(3, "three"), deletion(4, "four"), deletion(5, "five"), item(6, .participantJoin, by: other)])
        XCTAssertTrue(run.wait { self.ids(screen) == ["service-1", "service-5", "message-2", "more-5", "service-6"] })
        screen.send("toggleDeletion", ["5"])
        XCTAssertTrue(run.wait { self.ids(screen) == ["service-1", "service-5", "message-2", "message-3", "message-4", "message-5", "service-6"] })
        XCTAssertEqual(screen.value("rows").asList?.count, 4)
        XCTAssertEqual(Set(screen.value("rows").asList?.compactMap { $0.fields?["k"]?.asInt } ?? []).count, 4)
        screen.send("toggleDeletion", ["5"])
        XCTAssertTrue(run.wait { self.ids(screen).contains("more-5") })
    }

    func testDeletionsByTwoAdminsStayApart() throws {
        let run = try sample(), (screen, logs) = try open(run)
        logs.show([deletion(1, "one"), deletion(2, "two", by: other)])
        XCTAssertTrue(run.wait { self.ids(screen) == ["service-1", "message-1", "service-2", "message-2"] })
    }

    func testSearchTypesAndAdminsBecomeTheFilter() throws {
        let run = try sample(), (screen, logs) = try open(run), all = AdminLogEventsFlags.all
        XCTAssertEqual(logs.feeds.map(\.filter), [ChannelAdminEventLogFilter()])
        screen.send("search", ["glove"])
        XCTAssertTrue(run.wait { logs.feeds.count == 2 })
        XCTAssertEqual(logs.feeds.last?.filter, ChannelAdminEventLogFilter(query: "glove", events: all))
        logs.people = [RenderedChannelParticipant(participant: .creator(id: actor.id, adminInfo: nil, rank: nil), peer: EnginePeer(actor)), RenderedChannelParticipant(participant: .member(id: other.id, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: EnginePeer(other))]
        screen.send("open", ["filters"])
        XCTAssertTrue(run.wait { run.modal?.value("model").fields?["ready"] == true })
        let sheet = try XCTUnwrap(run.modal)
        XCTAssertEqual(sheet.value("model").fields?["admins"]?.asList?.map { $0.fields?["creator"] }, [true, false])
        XCTAssertEqual(run.shown("modal")?["title"]?.asString, run.labels.text("ChannelAdmins.RecentActions"))
        sheet.send("toggleGroup", ["members"])
        sheet.send("toggleGroup", ["settings"])
        sheet.send("toggleAdmin", [.string(String(actor.id.toInt64()))])
        XCTAssertTrue(run.wait { sheet.value("excludedAdmins").asList?.count == 1 })
        _ = run.window.emitted?("modalPrimary", [])
        XCTAssertTrue(run.wait { logs.feeds.count > 2 && run.modal == nil })
        XCTAssertEqual(logs.feeds.last?.filter, ChannelAdminEventLogFilter(query: "glove", events: [.deleteMessages, .editMessages, .pinnedMessages], adminPeerIds: [other.id]))
        XCTAssertEqual(screen.value("barStatus"), "Channel.EventLogs.TitleSelected")
    }

    func testAFilterChosenWhileSearchingEndsTheSearchAsOnTheMac() throws {
        let run = try sample(), (screen, logs) = try open(run)
        logs.show([item(1, .participantJoin)])
        try run.tap("page-button")
        XCTAssertTrue(run.wait { screen.value("searching") == true })
        _ = run.wait(0.1) { false }
        run.write("glove")
        XCTAssertTrue(run.wait { screen.value("query") == "glove" })
        logs.show([item(1, .participantJoin)])
        try run.tap("filters")
        XCTAssertTrue(run.wait { run.modal != nil && screen.value("searching") == false && screen.value("query") == "" })
        run.pages?.closeModal()
    }

    func testAFailedListOfAdminsIsReported() throws {
        let run = try sample(), (screen, logs) = try open(run)
        logs.people = nil
        screen.send("open", ["filters"])
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("UnknownError"))
        XCTAssertNil(run.modal)
        XCTAssertTrue(run.wait { screen.value("loadingFilters") == false })
    }

    func testASecondClickOpensOneLog() throws {
        let run = try sample(), profile = try run.open(diary.id)
        XCTAssertTrue(run.wait { profile.value("person") != .null })
        for _ in 0 ..< 2 { XCTAssertEqual(run.pages?.manage("recentActions", diary.id), true) }
        XCTAssertTrue(run.wait { run.page !== profile })
        _ = run.wait(0.3) { false }
        run.pages?.back()
        XCTAssertTrue(run.wait { run.page === profile })
    }

    func testAnEmptyLogSaysSo() throws {
        let run = try sample()
        for (peer, key) in [(club, "Group.EventLog.EmptyText"), (diary, "Channel.EventLog.EmptyText")] {
            let (screen, logs) = try open(run, peer), text = run.labels.text(key).replacingOccurrences(of: "**", with: "")
            XCTAssertFalse(run.wait(0.3) { self.texts(screen).contains { $0.contains(text) } })
            logs.show([])
            XCTAssertTrue(run.wait { self.texts(screen).contains { $0.replacingOccurrences(of: "**", with: "").contains(text) } }, key)
        }
    }

    func testEveryKindOfEventHasTheTextOfTheApp() throws {
        let run = try sample(), (screen, logs) = try open(run), link = ClientSampleChannels.invitation("kite-club"), topic = EngineMessageHistoryThread.Info(title: "Knots", icon: nil, iconColor: 0)
        func person(_ rights: TelegramChatAdminRightsFlags? = nil, banned: TelegramChatBannedRightsFlags? = nil) -> RenderedChannelParticipant {
            RenderedChannelParticipant(participant: .member(id: other.id, invitedAt: 0, adminInfo: rights.map { ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: $0), promotedBy: actor.id, canBeEditedByAccountPeer: false) },
                                                            banInfo: banned.map { ChannelParticipantBannedInfo(rights: TelegramChatBannedRights(flags: $0, untilDate: 0), restrictedBy: actor.id, timestamp: 0, isMember: true) }, rank: nil, subscriptionUntilDate: nil), peer: EnginePeer(other))
        }
        let actions: [AdminLogEventAction] = [
            .changeTitle(prev: "A", new: "B"), .changeAbout(prev: "A", new: "B"), .changeUsername(prev: "a", new: ""), .changePhoto(prev: ([], []), new: ([], [])), .changeStickerPack(prev: nil, new: nil), .toggleInvites(true), .toggleSignatures(true),
            .participantLeave, .participantJoin, .participantInvite(person()), .updateSlowmode(previous: nil, updated: 60), .startGroupCall, .endGroupCall, .updateGroupCallSettings(joinMuted: true), .deleteExportedInvitation(link),
            .editExportedInvitation(previous: link, updated: link), .revokeExportedInvitation(link), .participantJoinedViaInvite(invitation: link, joinedViaFolderLink: true), .changeHistoryTTL(previousValue: nil, updatedValue: 86_400),
            .changeAvailableReactions(previousValue: .all, updatedValue: .all), .changeAvailableReactions(previousValue: .all, updatedValue: .empty), .changeAvailableReactions(previousValue: .all, updatedValue: .limited([.builtin("👍")])),
            .createTopic(info: topic), .toggleAntiSpam(isEnabled: true), .toggleCopyProtection(true), .toggleForum(isForum: true), .togglePreHistoryHidden(true), .changeWallpaper(prev: nil, new: nil), .linkedPeerUpdated(previous: nil, updated: diary),
            .participantToggleAdmin(prev: person(), new: person([.canDeleteMessages])), .participantToggleBan(prev: person(), new: person(banned: [.banSendMedia])), .participantToggleBan(prev: person(), new: person(banned: [.banReadMessages])),
            .updateDefaultBannedRights(prev: TelegramChatBannedRights(flags: [], untilDate: 0), new: TelegramChatBannedRights(flags: [.banPinMessages], untilDate: 0)), .groupCallUpdateParticipantMuteStatus(peerId: other.id, isMuted: true),
            .participantJoinByRequest(invitation: link, approvedBy: other.id), .editRank(peerId: other.id, prev: "", new: "Scout"), .updatePinned(nil), .updatePinned(message("pinned")), .editMessage(prev: message("a"), new: message("b")),
            .deleteMessage(message("gone")), .sendMessage(message("sent")),
        ]
        for (index, action) in actions.enumerated() {
            let id = Int64(index + 1), event = String(id)
            logs.show([item(id, action)])
            XCTAssertTrue(run.wait(5) { self.ids(screen).first == "service-" + event }, "\(action)")
            _ = run.wait(0.1) { false }
            var shown: [String] = []
            screen.root.forEachDescendant { element in
                if ["summary-" + event, "body-" + event].contains(element.style.id) { shown += [element.style.text] + (element.style.spans.asList ?? []).compactMap { $0.fields?["text"]?.asString } }
            }
            XCTAssertFalse(shown.joined().trimmingCharacters(in: .whitespaces).isEmpty, "\(action)")
            XCTAssertFalse(shown.joined().contains("EventLog"), "\(action)")
        }
    }

    func testAnEditedMessageKeepsItsOriginal() throws {
        let photo = ClientSampleChannels.photo(0), old = message("Old words\nin two lines", [photo]), new = message("New words", [photo])
        let made = try XCTUnwrap(item(1, .editMessage(prev: old, new: new)).message(original: "Original message"))
        XCTAssertEqual(made.text, "New words")
        XCTAssertEqual(made.originalText?.heading, "Original message")
        XCTAssertEqual(made.originalText?.text, "Old words\nin two lines")
        let blocks = ClientParagraph.read(made, side: "incoming", allowsLinks: true)
        XCTAssertEqual(blocks.map(\.kind), [.plain, .preview])
        XCTAssertEqual(blocks.last?.runs.map(\.text).joined(), "Original message\nOld words\nin two lines")
        let run = try sample(), (screen, logs) = try open(run)
        logs.show([item(1, .editMessage(prev: message("Old"), new: message("New"))), item(2, .editMessage(prev: old, new: new))])
        XCTAssertTrue(run.wait { screen.value("rows").asList?.count == 2 })
        let heights = ["1", "2"].map { data(screen, $0)["h"]?.asInt ?? 0 }
        XCTAssertGreaterThan(heights[1] - heights[0], 150)
    }

    func testAMessageShowsWhenItWasDeleted() throws {
        let made = try XCTUnwrap(deletion(9, "gone").message(original: ""))
        XCTAssertEqual(made.timestamp, 1_700_000_109)
        XCTAssertTrue(made.customTags.isEmpty)
        XCTAssertNil(item(1, .participantJoin).message(original: ""))
        XCTAssertNil(item(1, .updatePinned(nil)).message(original: ""))
    }

    func testTheHeaderSearchesAndEscapeEndsTheSearch() throws {
        let run = try sample(), (screen, logs) = try open(run)
        logs.show([item(1, .participantJoin)])
        XCTAssertTrue(run.wait { run.shown("page")?["header"] == true && run.shown("page")?["button"]?.fields?["image"] == "icon.chatSearch" })
        try run.tap("page-button")
        XCTAssertTrue(run.wait { screen.value("searching") == true })
        run.write("glove")
        XCTAssertTrue(run.wait { screen.value("query") == "glove" && logs.feeds.last?.filter.query == "glove" })
        run.escape()
        XCTAssertTrue(run.wait { screen.value("searching") == false && screen.value("query") == "" })
        XCTAssertTrue(run.page === screen)
        try run.tap("page-button")
        XCTAssertTrue(run.wait { screen.value("searching") == true })
        _ = run.wait(0.1) { false }
        try run.tap("page-button")
        _ = run.wait(0.5) { false }
        XCTAssertEqual(screen.value("searching"), false)
        run.escape()
        XCTAssertTrue(run.wait { run.page !== screen })
    }

    func testTheSampleLogFiltersAndLoadsItsPages() throws {
        let logs = ClientSampleEventLogs(SamplePeers.id(1))
        func loaded(_ filter: ChannelAdminEventLogFilter, all: Bool = false) throws -> [AdminLogItem] {
            let feed = logs.feed(club.id, filter)
            var page = try XCTUnwrap(first(feed.pages) { $0.isLoaded })
            while all, page.hasMore {
                let count = page.items.count
                feed.more()
                page = try XCTUnwrap(first(feed.pages) { $0.items.count > count })
            }
            return page.items
        }
        XCTAssertEqual(try loaded(ChannelAdminEventLogFilter()).count, ClientSampleEventLogs.page)
        let everything = try loaded(ChannelAdminEventLogFilter(), all: true)
        XCTAssertEqual(everything.count, 23)
        XCTAssertEqual(Set(everything.map(\.id)).count, 23)
        XCTAssertEqual(try loaded(ChannelAdminEventLogFilter(query: "gate")).count, 1)
        XCTAssertEqual(try loaded(ChannelAdminEventLogFilter(events: [.deleteMessages])).count, 4)
        XCTAssertEqual(try loaded(ChannelAdminEventLogFilter(events: [.deleteMessages], adminPeerIds: [SamplePeers.id(1)])).count, 1)
    }
}
