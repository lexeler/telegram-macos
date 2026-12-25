import LoomCore
import XCTest

final class InviteEditRuleTests: XCTestCase {
    private func screen(username: String = "", limit: Int = 1000) throws -> ScreenHarness {
        let harness = try ScreenHarness("invite.edit", state: ["peerId": "100"], sources: [
            "peers.peer": sample("{\"kind\": \"channel\", \"username\": \"\(username)\"}"),
            "account.config": .int(limit), "time.now": .int(1_765_800_000),
        ])
        harness.handle("appear")
        return harness
    }

    func testTheSubscriptionFeeStartsAtFiveHundredAndNeverPassesTheServerLimit() throws {
        let harness = try screen()
        harness.handle("toggle", [.string("subscription")])
        XCTAssertEqual(harness.state("fee"), .string("500"))
        harness.handle("input", [.string("fee"), .string("5000")])
        XCTAssertEqual(harness.state("fee"), .string("1000"))
        XCTAssertEqual(harness.calls("ui.shake"), [[.string("fee")]])
        harness.handle("input", [.string("fee"), .string("12a0")])
        XCTAssertEqual(harness.state("fee"), .string("120"))
        let small = try screen(limit: 300)
        small.handle("toggle", [.string("subscription")])
        XCTAssertEqual(small.state("fee"), .string("300"))
    }

    func testAPaidLinkNeedsAnAmountAndIsCreatedWithIt() throws {
        let harness = try screen()
        harness.handle("toggle", [.string("subscription")])
        harness.handle("input", [.string("fee"), .string("")])
        harness.handle("primary")
        XCTAssertEqual(harness.calls("ui.shake"), [[.string("fee")]])
        XCTAssertEqual(harness.calls("peers.createInviteLink").count, 0)
        harness.handle("input", [.string("fee"), .string("120")])
        harness.handle("primary")
        harness.handle("primary")
        let created = harness.calls("peers.createInviteLink")
        XCTAssertEqual(created.count, 1)
        XCTAssertEqual(created.first?[1].fields?["stars"]?.asDouble, 120)
        XCTAssertEqual(created.first?[1].fields?["requestNeeded"], .bool(false))
        harness.answer("peers.createInviteLink", .string("https://t.me/+New"))
        XCTAssertEqual(harness.calls("ui.done"), [[.string("https://t.me/+New")]])
    }

    func testApprovalCannotBeSwitchedOnForAPaidOrAPublicLink() throws {
        let group = try screen()
        group.handle("toggle", [.string("approval")])
        XCTAssertEqual(group.state("approval"), .bool(true))
        group.handle("toggle", [.string("approval")])
        XCTAssertEqual(group.state("approval"), .bool(false))
        group.handle("toggle", [.string("subscription")])
        group.handle("toggle", [.string("approval")])
        XCTAssertEqual(group.state("approval"), .bool(false))
        let local = try screen(username: "designchat")
        local.handle("toggle", [.string("approval")])
        XCTAssertEqual(local.state("approval"), .bool(false))
    }
}
