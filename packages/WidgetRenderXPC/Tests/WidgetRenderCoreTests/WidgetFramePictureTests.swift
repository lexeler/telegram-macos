import Foundation
import PlatformServices
import WidgetRenderContract
import XCTest

final class WidgetFramePictureTests: XCTestCase {
    private func picture(slot: Int = 1, pixelWidth: Int = 3, pixelHeight: Int = 2, count: Int = 24) -> WidgetFramePicture? {
        WidgetFramePicture(number: 5, slot: slot, width: 3, height: 9, top: 1, sizes: 4, pixelWidth: pixelWidth, pixelHeight: pixelHeight, pixels: Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0) }))
    }

    func testAFrameArrivesAsItWasSent() throws {
        let sent = try XCTUnwrap(picture()), found = try XCTUnwrap(WidgetFramePicture(sent.encoded))
        XCTAssertEqual([found.number, found.slot, found.sizes, found.pixelWidth, found.pixelHeight], [5, 1, 4, 3, 2])
        XCTAssertEqual([found.width, found.height, found.top], [3, 9, 1])
        XCTAssertEqual(found.surface.copyBytes(offset: 12, count: 12), sent.pixels.suffix(12))
        XCTAssertNil(found.surface.copyBytes(offset: 12, count: 13))
        XCTAssertNil(found.surface.copyBytes(offset: -1, count: 1))
        XCTAssertTrue(WidgetSurfaceAllocation.acceptable(found.surface))
    }

    func testAFrameThatLiesAboutItsSizeIsRefused() throws {
        XCTAssertNil(picture(count: 23))
        XCTAssertNil(picture(count: 25))
        XCTAssertNil(picture(slot: WidgetRenderLimits.slots))
        XCTAssertNil(picture(pixelWidth: 0, count: 0))
        XCTAssertNil(picture(pixelWidth: -3, pixelHeight: -2))
        XCTAssertNil(picture(pixelWidth: .max, pixelHeight: 2))
        let encoded = try XCTUnwrap(picture()).encoded
        for count in 0 ..< encoded.count { XCTAssertNil(WidgetFramePicture(encoded.prefix(count)), "\(count) bytes") }
        XCTAssertNil(WidgetFramePicture(encoded + [0]))
        // The width of the pixels is the last but one number of the head.
        let width = encoded.range(of: Data([0, 0, 0, 3, 0, 0, 0, 2])) ?? encoded.range(of: Data([3, 0, 0, 0, 2, 0, 0, 0]))
        for byte in try XCTUnwrap(width) {
            var changed = encoded
            changed[byte] ^= 0x40
            XCTAssertNil(WidgetFramePicture(changed))
        }
    }

    func testAFrameOverTheLimitIsRefused() {
        let width = 4096, rows = WidgetFramePicture.maximumBytes / (width * 4) + 1
        XCTAssertNil(picture(pixelWidth: width, pixelHeight: rows, count: 0))
        XCTAssertNil(WidgetFramePicture(number: 1, slot: 0, width: 1, height: 1, top: 0, sizes: 0, pixelWidth: width, pixelHeight: rows, pixels: Data(count: width * 4 * rows)))
    }
}
