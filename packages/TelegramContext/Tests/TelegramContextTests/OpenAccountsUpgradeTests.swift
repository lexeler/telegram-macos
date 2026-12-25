import Postbox
import TelegramCore
import XCTest
@testable import TelegramContext

final class OpenAccountsUpgradeTests: XCTestCase {
    private let first = AccountRecordId(rawValue: 1)

    func testAnUpgradeThatAdvancesShowsTheAverageOfAllAccounts() {
        let (progress, running) = OpenAccounts.upgrade(of: [.ready(first, nil, 0), .upgrading(0.5)])
        XCTAssertEqual(progress, 0.75, accuracy: 0.0001)
        XCTAssertTrue(running)
    }

    func testAnAccountThatFailedToOpenIsNotAnUpgradeUnderWay() {
        // The engine reports a failure as an upgrade at 0, and the average of a ready and a failed account is 0.5.
        let alone = OpenAccounts.upgrade(of: [.upgrading(0)])
        XCTAssertEqual(alone.progress, 0)
        XCTAssertFalse(alone.running)
        let withReady = OpenAccounts.upgrade(of: [.ready(first, nil, 0), .upgrading(0)])
        XCTAssertEqual(withReady.progress, 0.5, accuracy: 0.0001)
        XCTAssertFalse(withReady.running)
    }

    func testAFailureAfterProgressStopsTheUpgrade() {
        XCTAssertTrue(OpenAccounts.upgrade(of: [.upgrading(0.6)]).running)
        XCTAssertFalse(OpenAccounts.upgrade(of: [.upgrading(0)]).running)
    }
}
