import Foundation
import InputDataUI
@testable import TelegramStart
import XCTest

final class StartUpgradeTests: XCTestCase {
    private static var start: TelegramStart?

    func testAnUpgradeOfTheDatabaseIsShownInTheWindow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let start = try TelegramStart(folder: folder, size: TelegramStart.size, warn: { _ in })
        Self.start = start
        XCTAssertNil(DatabaseUpgradeOverlay.existing(in: start.window))
        start.shared.showUpgrade(0.4, true)
        XCTAssertNotNil(DatabaseUpgradeOverlay.existing(in: start.window))
    }

    func testAnOpenThatFailedTakesTheOverlayAwayAndAZeroDoesNotShowIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let start = try TelegramStart(folder: folder, size: TelegramStart.size, warn: { _ in })
        Self.start = start
        start.shared.showUpgrade(0, false)
        XCTAssertNil(DatabaseUpgradeOverlay.existing(in: start.window))
        start.shared.showUpgrade(0.3, true)
        let overlay = try XCTUnwrap(DatabaseUpgradeOverlay.existing(in: start.window))
        XCTAssertFalse(overlay.isDismissing)
        start.shared.showUpgrade(0.5, false)
        XCTAssertTrue(overlay.isDismissing)
    }
}
