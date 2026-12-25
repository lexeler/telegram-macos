import LoomCore
import XCTest

final class InviteDetailsRuleTests: XCTestCase {
    private func details(_ overrides: String = "", pricing: String = "null", joinedCount: Int = 3) -> Value {
        var fields = sample("""
        {"link": "https://t.me/+Abc", "revoked": false, "permanent": false, "expiresAt": null, "usageLimit": null, "usedCount": 3, "pricing": \(pricing),
         "admin": {"id": "1", "date": 1699995600, "bot": false, "user": {"firstName": "Alice", "lastName": "Smith"}},
         "requestedCount": 0, "requested": [], "joinedCount": \(joinedCount), "joined": [], "moreRequested": false, "moreJoined": false}
        """).fields ?? [:]
        for (key, value) in sample("{\(overrides)}").fields ?? [:] { fields[key] = value }
        return .record(LoomRecord(fields))
    }

    private func screen(_ overrides: String = "", pricing: String = "null", joinedCount: Int = 3) throws -> ScreenHarness {
        try ScreenHarness("invite.details", state: ["peerId": "100", "link": "https://t.me/+Abc"],
                          sources: ["time.now": .int(1_700_000_000), "peers.inviteLinkDetails": details(overrides, pricing: pricing, joinedCount: joinedCount)])
    }

    private func actions(_ overrides: String) throws -> [String] {
        let harness = try screen(overrides)
        harness.handle("linkMenu")
        return harness.menuActions()
    }

    func testTheMenuFollowsWhatTheLinkAllows() throws {
        XCTAssertEqual(try actions(""), ["copy", "share", "qr", "edit", "revoke"])
        XCTAssertEqual(try actions("\"expiresAt\": 1699999999"), ["copy", "edit", "revoke"])
        XCTAssertEqual(try actions("\"expiresAt\": 1700000001"), ["copy", "share", "qr", "edit", "revoke"])
        XCTAssertEqual(try actions("\"usageLimit\": 3, \"usedCount\": 3"), ["copy", "edit", "revoke"])
        XCTAssertEqual(try actions("\"usageLimit\": 5, \"usedCount\": 3"), ["copy", "share", "qr", "edit", "revoke"])
        XCTAssertEqual(try actions("\"permanent\": true"), ["copy", "share", "qr", "revoke"])
        XCTAssertEqual(try actions("\"revoked\": true"), ["copy"])
        XCTAssertEqual(try actions("\"admin\": {\"id\": \"1\", \"date\": 1, \"bot\": true}"), ["copy", "share", "qr", "edit"])
    }

    func testAnEndedLinkCannotBeSharedEvenByAStaleMenu() throws {
        let harness = try screen("\"usageLimit\": 3, \"usedCount\": 3")
        harness.handle("linkAction", [.string("share")])
        harness.handle("linkAction", [.string("qr")])
        XCTAssertEqual(harness.calls("ui.share").count, 0)
        XCTAssertEqual(harness.calls("ui.modal").count, 0)
        let live = try screen()
        live.handle("linkAction", [.string("share")])
        XCTAssertEqual(live.calls("ui.share"), [[.string("https://t.me/+Abc")]])
    }

    func testTheSubscriptionCardShowsThePriceAndTheRevenueInDollars() throws {
        let harness = try screen(pricing: "{\"stars\": \"500\", \"nanos\": 0}", joinedCount: 3)
        let all = allTexts(harness)
        XCTAssertTrue(all.contains("500 / month x 3"), "\(all)")
        XCTAssertTrue(all.contains("You get approximately ~$19.5 monthly"), "\(all)")
        let nobody = allTexts(try screen(pricing: "{\"stars\": \"500\", \"nanos\": 0}", joinedCount: 0))
        XCTAssertFalse(nobody.contains { $0.hasPrefix("You get approximately") }, "\(nobody)")
    }

    func testRevokingTheLinkClosesTheScreenAndAFailureOnlyShowsAnError() throws {
        let harness = try screen()
        harness.handle("linkAction", [.string("revoke")])
        XCTAssertEqual(harness.calls("ui.confirm").count, 1)
        harness.handle("revokeConfirmed")
        harness.handle("revokeConfirmed")
        XCTAssertEqual(harness.calls("peers.revokeInviteLink").count, 1)
        harness.answer("peers.revokeInviteLink", .null)
        XCTAssertEqual(harness.calls("ui.done").count, 1)
        let failing = try screen()
        failing.handle("revokeConfirmed")
        failing.fail("peers.revokeInviteLink", .string("boom"))
        XCTAssertEqual(failing.calls("ui.done").count, 0)
        XCTAssertEqual(failing.calls("ui.info").count, 1)
    }

    func testScrollingLoadsRequestsBeforeJoinedPeople() throws {
        let both = try screen("\"moreRequested\": true, \"moreJoined\": true")
        both.handle("scrollEnd")
        XCTAssertEqual(both.calls("peers.moreInviteImporters"), [[.string("100"), .string("https://t.me/+Abc"), .bool(true)]])
        let joined = try screen("\"moreJoined\": true")
        joined.handle("scrollEnd")
        XCTAssertEqual(joined.calls("peers.moreInviteImporters"), [[.string("100"), .string("https://t.me/+Abc"), .bool(false)]])
        let none = try screen()
        none.handle("scrollEnd")
        XCTAssertEqual(none.calls("peers.moreInviteImporters").count, 0)
    }

    private func allTexts(_ harness: ScreenHarness) -> [String] {
        let root: Element? = harness.runtime.root
        func collect(_ element: Element) -> [String] { (element.kind == .text ? [element.style.text] : []) + element.children.flatMap(collect) }
        return root.map(collect) ?? []
    }
}
