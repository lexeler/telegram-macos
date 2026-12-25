import LoomUI
@testable import TelegramStart
import XCTest

final class StartVisibilityTests: XCTestCase {
    func testAHiddenWindowDrawsNoFramesAndAShownOneGoesOn() {
        let frames = LoomScreenFrames.shared, center = NotificationCenter(), change = Notification.Name("change")
        var isVisible = true, times: [Double] = []
        let link = frames.link { _ in times.append(frames.frameTime) }
        let subscription = drawOnlyWhileVisible([change], in: center) { isVisible }
        defer {
            link.invalidate()
            subscription.dispose()
            frames.isForeground = true
        }
        func framesAfterAChange(_ visible: Bool) -> Int {
            isVisible = visible
            center.post(name: change, object: nil)
            let before = frames.deliveredFrames
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
            return frames.deliveredFrames - before
        }
        XCTAssertGreaterThan(framesAfterAChange(true), 3)
        XCTAssertEqual(framesAfterAChange(false), 0)
        let hidden = times.count
        XCTAssertGreaterThan(framesAfterAChange(true), 3)
        XCTAssertGreaterThan(times[hidden] - times[hidden - 1], 0.25)
        subscription.dispose()
        XCTAssertGreaterThan(framesAfterAChange(false), 3)
    }
}
