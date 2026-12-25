import LoomCore
import XCTest

final class JoinScreenRuleTests: XCTestCase {
    private func preview(count: Int, participants: String) -> Value {
        sample("{\"title\": \"Builders\", \"count\": \(count), \"avatar\": \"peer:1\", \"participants\": \(participants)}")
    }

    private func screen(_ preview: Value) throws -> ScreenHarness {
        try ScreenHarness("invite.joinPreview", state: ["hash": "builders", "preview": preview])
    }

    func testTheStripNamesTheFirstThreeMembersAndCountsTheRest() throws {
        let harness = try screen(preview(count: 1500, participants: """
        [{"kind": "user", "firstName": "Ann", "lastName": "Lee", "phone": null, "anonymous": false, "avatar": "peer:2"},
         {"kind": "filter", "category": 1, "avatar": "peer:3"}, {"kind": "repost", "avatar": "peer:4"},
         {"kind": "user", "firstName": "Fourth", "avatar": "peer:5"}]
        """))
        XCTAssertEqual(harness.element("participants")?.style.accessibilityValue.asString, "Ann, Contacts, Repost Story, +1497")
        XCTAssertNotNil(harness.element("remaining"))
        XCTAssertNotNil(harness.element("joinLinkPreview:member:2"))
        XCTAssertNil(harness.element("joinLinkPreview:member:3"))
    }

    func testAMemberIsNamedByFirstNameThenLastNameThenPhoneThenDeleted() throws {
        let harness = try screen(preview(count: 3, participants: """
        [{"kind": "user", "firstName": "", "lastName": "Lee", "phone": "+1", "anonymous": false},
         {"kind": "user", "firstName": null, "lastName": null, "phone": "+1555", "anonymous": false},
         {"kind": "user", "firstName": null, "lastName": null, "phone": null, "anonymous": false}]
        """))
        XCTAssertEqual(harness.element("participants")?.style.accessibilityValue.asString, "Lee, +1555, Deleted Account")
        XCTAssertNil(harness.element("remaining"))
    }

    func testAnUnknownFilterAndAnAnonymousUserGetSafeNames() throws {
        let harness = try screen(preview(count: 2, participants: """
        [{"kind": "filter", "category": 3}, {"kind": "user", "firstName": "Hidden", "anonymous": true}]
        """))
        XCTAssertEqual(harness.element("participants")?.style.accessibilityValue.asString, " , Author Hidden")
    }

    func testEveryAnswerOfTheServerHasItsOwnNotice() throws {
        for (status, call, count) in [("tooMuchJoined", "ui.publish", 1), ("tooMuchUsers", "ui.info", 1), ("flood", "ui.info", 1), ("generic", "ui.info", 1)] {
            let harness = try screen(preview(count: 5, participants: "[]"))
            harness.handle("primary")
            harness.answer("peers.joinInvite", .record(["status": .string(status)]))
            XCTAssertEqual(harness.calls(call).count, count, status)
            XCTAssertEqual(harness.calls("ui.done").count, 0, status)
            XCTAssertEqual(harness.state("phase"), .string("preview"), status)
        }
        let joined = try screen(preview(count: 5, participants: "[]"))
        joined.handle("primary")
        joined.answer("peers.joinInvite", .record(["status": "joined"]))
        XCTAssertEqual(joined.calls("ui.done").count, 1)
        XCTAssertEqual(joined.state("phase"), .string("finished"))
    }

    func testTheFullGroupNoticeNamesTheLimit() throws {
        let harness = try screen(preview(count: 5, participants: "[]"))
        harness.handle("primary")
        harness.answer("peers.joinInvite", .record(["status": "tooMuchUsers"]))
        XCTAssertEqual(harness.calls("ui.info"), [[.string("Sorry, this group is full. You cannot add any more members here.")]])
    }
}
