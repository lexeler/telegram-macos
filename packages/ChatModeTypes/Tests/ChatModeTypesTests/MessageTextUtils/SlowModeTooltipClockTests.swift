import Foundation
import LoomUI
import TelegramUtils
import XCTest
@testable import ChatModeTypes

final class SlowModeTooltipClockTests: XCTestCase {
    override func tearDown() {
        presentSlowModeTooltip = nil
        super.tearDown()
    }

    private func firstText(of slowMode: SlowMode) -> String? {
        var counting: ((@escaping (String) -> Bool) -> Void)?
        presentSlowModeTooltip = { _, _, update in counting = update }
        showSlowModeTimeoutTooltip(slowMode, at: .init(view: LoomPlatformView(), rect: .zero))
        var text: String?
        let arrived = expectation(description: "the tooltip counts")
        arrived.assertForOverFulfill = false
        counting?({ shown in
            text = shown
            arrived.fulfill()
            return false
        })
        wait(for: [arrived], timeout: 1.5)
        return text
    }

    func testTheTooltipCountsTheTimeTheServerSaysOnAnyClock() {
        for difference: Int32 in [-7200, 0, 7200] {
            let server = Int32(Date().timeIntervalSince1970) + difference
            XCTAssertEqual(firstText(of: SlowMode(validUntil: server + 30, timeout: 30)), slowModeTooltipText(30), "a computer \(-difference) seconds off")
        }
    }
}
