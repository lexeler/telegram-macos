import Foundation
import LoomCore
import XCTest
@testable import ChatExportUI

private final class Session {}

final class ExportBannerTests: XCTestCase {
    func testBannerOpensTheExportAfterItFinished() {
        let running = RunningExport()
        weak var session: Session?
        var presented: AnyObject?
        var action: ((String, [Value]) -> Void)?
        do {
            let created = Session()
            session = created
            XCTAssertTrue(running.claim(created))
            action = exportBannerAction(created) { presented = $0 }
            running.release(created)
        }
        action?("showProgress", [])
        XCTAssertNotNil(presented)
        XCTAssertTrue(presented === session)
        presented = nil
        action = nil
        XCTAssertNil(session)
    }
}
