import InAppSettings
import LoomNavigation
@testable import TelegramStart
import XCTest

final class StartInterfaceScaleTests: XCTestCase {
    func testTheWindowFollowsTheInterfaceScale() {
        let scale = FastSettings.interfaceScale
        defer {
            FastSettings.interfaceScale = scale
            LoomWindowScale.shared.setPercent(100)
        }
        FastSettings.interfaceScale = 125
        withExtendedLifetime(StartInterfaceScale()) {
            XCTAssertEqual(LoomWindowScale.shared.percent, 125)
            FastSettings.interfaceScale = 150
            XCTAssertEqual(LoomWindowScale.shared.percent, 150)
        }
        FastSettings.interfaceScale = 175
        XCTAssertEqual(LoomWindowScale.shared.percent, 150)
    }
}
