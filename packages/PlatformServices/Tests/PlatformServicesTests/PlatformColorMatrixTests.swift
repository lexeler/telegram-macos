import XCTest
@testable import PlatformServices

final class PlatformColorMatrixTests: XCTestCase {
    private let matrix = PlatformColorMatrix(rows: [[1, 0.5, 0.25], [0, 0.75, 0], [0.125, 0, 2]])

    func testCoefficientsFollowTheChannelOrderOfTheBitmap() {
        XCTAssertEqual(matrix.coefficients(channels: [0, 1, 2]), [1024, 0, 128, 0, 512, 768, 0, 0, 256, 0, 2048, 0, 0, 0, 0, 1024])
        XCTAssertEqual(matrix.coefficients(channels: [2, 1, 0]), [2048, 0, 256, 0, 0, 768, 512, 0, 128, 0, 1024, 0, 0, 0, 0, 1024])
    }

    func testPixelsAreMultipliedAndKeepTheirAlpha() {
        var pixels: [UInt8] = [0, 0, 255, 255, 20, 40, 60, 128, 0, 0, 0, 7, 9, 9]
        matrix.multiply(bgra: &pixels)
        XCTAssertEqual(pixels, [32, 0, 255, 255, 48, 30, 85, 128, 0, 0, 0, 7, 9, 9])
    }

    func testColorsStayWithinTheirBounds() {
        var pixels: [UInt8] = [100, 100, 100, 255]
        PlatformColorMatrix(rows: [[4, 4, 4], [-4, 0, 0], [0, 0, 1]]).multiply(bgra: &pixels)
        XCTAssertEqual(pixels, [100, 0, 255, 255])
    }

    func testAPlatformWithoutNativeBitmapsReportsThatNothingWasDrawn() {
        XCTAssertFalse(Platform.headless().multiplyColors(of: NSObject(), by: matrix))
        XCTAssertFalse(Platform.headless().mapChroma8(from: NSObject(), to: NSObject(), table: Array(UInt8.min...UInt8.max)))
    }
}
