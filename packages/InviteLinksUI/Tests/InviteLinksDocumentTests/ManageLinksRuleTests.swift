import LoomCore
import XCTest

final class ManageLinksRuleTests: XCTestCase {
    private let url = "https://t.me/+"

    private func link(_ name: String, _ extra: String = "") -> String {
        "{\"url\": \"\(url)\(name)\", \"revoked\": false, \"permanent\": false, \"approval\": false\(extra)}"
    }

    private func screen(active: [String] = [], revoked: [String] = [], isAdmin: Bool = false, bot: Bool = false, canLoadMore: Bool = false, probes: String = "") throws -> ScreenHarness {
        let data = sample("""
        {"ready": true, "isAdmin": \(isAdmin), "isChannel": false, "publicURL": null, "joined": [], "creators": [], "canLoadMore": \(canLoadMore), "totalCount": 3,
         "primary": {"url": "\(url)Primary", "revoked": false, "permanent": true, "approval": false, "joined": 3},
         "active": [\(active.joined(separator: ","))], "revoked": [\(revoked.joined(separator: ","))],
         "peer": {"id": "100", "title": "Design Chat"},
         "admin": \(isAdmin ? "{\"id\": \"9\", \"title\": \"Bob\", \"bot\": \(bot)}" : "null")}
        """)
        return try ScreenHarness("invite.links", probes: probes, state: ["peerId": "100"], sources: ["time.now": .int(1_765_800_000), "peers.inviteLinks": data])
    }

    private func action(_ name: String, _ link: String) -> Value {
        .record(["url": .string(url + link), "action": .string(name)])
    }

    func testEveryRowSaysWhoJoinedWhatIsLeftAndWhetherTheLinkEnded() throws {
        let revoked = "\"revoked\": false"
        let harness = try screen(active: [
            link("Soon", ", \"joined\": 12, \"expires\": 1765818000"),
            link("Full", ", \"limit\": 10, \"joined\": 10"),
            link("Late", ", \"joined\": 2, \"requested\": 4, \"expires\": 1765799900"),
            link("Open", ", \"limit\": 50"),
            link("Half", ", \"limit\": 50, \"joined\": 20, \"requested\": 3"),
            link("Asked", ", \"joined\": 5, \"requested\": 3"),
            link("Only", ", \"requested\": 3"),
        ], revoked: [
            link("Gone").replacingOccurrences(of: revoked, with: "\"revoked\": true"),
            link("Used", ", \"joined\": 7").replacingOccurrences(of: revoked, with: "\"revoked\": true"),
        ], probes: "on probeUsage(url) { probeOut = usage(selected(url)) }")
        let expected = [
            ("Soon", "12 joined • expires in 05:00:00"), ("Full", "10 joined • expired"), ("Late", "2 joined • expired"), ("Open", "50 can join"),
            ("Half", "20 joined • 30 remaining"), ("Asked", "5 joined, 3 requests"), ("Only", "3 requests"), ("Gone", "no one joined"), ("Used", "7 joined"),
        ]
        for (name, text) in expected {
            harness.handle("probeUsage", [.string(url + name)])
            XCTAssertEqual(harness.state("probeOut"), .string(text), name)
        }
    }

    func testTheMenuOffersOnlyWhatTheLinkStillAllows() throws {
        let active = [link("Live", ", \"joined\": 1"), link("Late", ", \"expires\": 1765799900"), link("Forever").replacingOccurrences(of: "\"permanent\": false", with: "\"permanent\": true")]
        let revoked = [link("Gone").replacingOccurrences(of: "\"revoked\": false", with: "\"revoked\": true")]
        let harness = try screen(active: active, revoked: revoked)
        harness.handle("linkMenu", [.string(url + "Live")])
        XCTAssertEqual(harness.menuActions(), ["copy", "share", "qr", "edit", "revoke"])
        harness.handle("linkMenu", [.string(url + "Late")])
        XCTAssertEqual(harness.menuActions(), ["copy", "edit", "revoke"])
        harness.handle("linkMenu", [.string(url + "Forever")])
        XCTAssertEqual(harness.menuActions(), ["copy", "share", "qr", "revoke"])
        harness.handle("linkMenu", [.string(url + "Gone")])
        XCTAssertEqual(harness.menuActions(), ["delete"])
        harness.handle("linkMenu", [.string(url + "Primary")])
        XCTAssertEqual(harness.menuActions(), ["copy", "qr", "revoke"])
    }

    func testABotsLinksCannotBeRevokedFromTheList() throws {
        let harness = try screen(active: [link("Live")], isAdmin: true, bot: true)
        harness.handle("linkMenu", [.string(url + "Live")])
        XCTAssertEqual(harness.menuActions(), ["copy", "share", "qr", "edit"])
        harness.handle("linkAction", [action("revoke", "Live")])
        XCTAssertEqual(harness.calls("ui.confirm").count, 0)
    }

    func testShareAndCopyAreRefusedWhenTheLinkCannotBeUsed() throws {
        let revoked = [link("Gone").replacingOccurrences(of: "\"revoked\": false", with: "\"revoked\": true")]
        let harness = try screen(active: [link("Live"), link("Late", ", \"expires\": 1765799900")], revoked: revoked)
        harness.handle("linkAction", [action("share", "Late")])
        harness.handle("linkAction", [action("copy", "Gone")])
        XCTAssertEqual(harness.calls("ui.share").count, 0)
        XCTAssertEqual(harness.calls("ui.copy").count, 0)
        harness.handle("linkAction", [action("share", "Live")])
        harness.handle("linkAction", [action("copy", "Live")])
        XCTAssertEqual(harness.calls("ui.share"), [[.string(url + "Live")]])
        XCTAssertEqual(harness.calls("ui.copy").count, 1)
    }

    func testRevokingAsksFirstAndRevokesTheConfirmedLinkOnce() throws {
        let harness = try screen(active: [link("Live")])
        harness.handle("linkAction", [action("revoke", "Live")])
        XCTAssertEqual(harness.calls("ui.confirm").count, 1)
        XCTAssertEqual(harness.calls("peers.revokeInviteLink").count, 0)
        harness.handle("revokeConfirmed")
        harness.handle("revokeConfirmed")
        XCTAssertEqual(harness.calls("peers.revokeInviteLink"), [[.string("100"), .string(url + "Live")]])
        harness.answer("peers.revokeInviteLink", .null)
        XCTAssertEqual(harness.calls("ui.success").count, 1)
    }

    func testAConfirmedRevokeWaitsWhileAnotherLinkIsBeingDeleted() throws {
        let revoked = [link("Gone").replacingOccurrences(of: "\"revoked\": false", with: "\"revoked\": true")]
        let harness = try screen(active: [link("Live")], revoked: revoked)
        harness.handle("linkAction", [action("revoke", "Live")])
        harness.handle("linkAction", [action("delete", "Gone")])
        harness.handle("revokeConfirmed")
        XCTAssertEqual(harness.calls("peers.revokeInviteLink").count, 0)
        XCTAssertEqual(harness.calls("peers.deleteInviteLink").count, 1)
    }

    func testAFailedRevokeIsReportedUnlessTheUserCancelled() throws {
        let harness = try screen(active: [link("Live")])
        for (error, notices) in [("cancelled", 0), ("boom", 1)] {
            harness.handle("linkAction", [action("revoke", "Live")])
            harness.handle("revokeConfirmed")
            harness.fail("peers.revokeInviteLink", .string(error))
            XCTAssertEqual(harness.calls("ui.info").count, notices, error)
        }
    }

    func testOnlyRevokedLinksCanBeDeletedAndTheListLoadsMoreOnlyWhenThereIsMore() throws {
        let revoked = [link("Gone").replacingOccurrences(of: "\"revoked\": false", with: "\"revoked\": true")]
        let harness = try screen(active: [link("Live")], revoked: revoked, canLoadMore: true)
        harness.handle("linkAction", [action("delete", "Live")])
        XCTAssertEqual(harness.calls("peers.deleteInviteLink").count, 0)
        harness.handle("linkAction", [action("delete", "Gone")])
        XCTAssertEqual(harness.calls("peers.deleteInviteLink"), [[.string("100"), .string(url + "Gone")]])
        harness.handle("scrollEnd")
        XCTAssertEqual(harness.calls("peers.moreInviteLinks").count, 1)
        let complete = try screen(active: [link("Live")])
        complete.handle("scrollEnd")
        XCTAssertEqual(complete.calls("peers.moreInviteLinks").count, 0)
    }
}
