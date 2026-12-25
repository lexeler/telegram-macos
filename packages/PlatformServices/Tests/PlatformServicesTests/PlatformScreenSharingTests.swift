import PlatformServices
import XCTest

final class PlatformScreenSharingTests: XCTestCase {
    func testHeadlessOffersNoSources() {
        XCTAssertNil(Platform.headless().screenSharing)
    }

    private final class Sources: PlatformScreenSharing {
        func sources() -> [PlatformShareSource] { [] }
        func observeSources(_ handler: @escaping ([PlatformShareSource]) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview? { nil }
    }

    func testSharingIsAvailableExactlyWhereTheSystemListsSources() {
        let previous = Platform.current
        defer { Platform.install(previous) }
        Platform.install(Platform.headless())
        XCTAssertFalse(Platform.current.screens.captureAvailable)
        XCTAssertFalse(Platform.current.screens.requestCaptureAccess())
        Platform.install(Platform.headless(screenSharing: Sources()))
        XCTAssertTrue(Platform.current.screens.captureAvailable)
        XCTAssertTrue(Platform.current.screens.requestCaptureAccess())
    }
}
