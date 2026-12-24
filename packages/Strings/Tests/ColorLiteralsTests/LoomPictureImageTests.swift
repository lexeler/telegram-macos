#if !canImport(CoreGraphics)
import Colors
import Foundation
import LoomCore
import PlatformServices
import XCTest

final class LoomPictureImageTests: XCTestCase {
    private let platform = Platform.headless()

    private func picture() throws -> LoomPixelImage {
        try XCTUnwrap(LoomPixelImage(width: 2, height: 1, bytesPerRow: 12, pixels: [200, 100, 50, 255, 40, 20, 10, 128, 9, 9, 9, 9]))
    }

    private func sameInRGBA() throws -> AnyObject {
        let pixels = PlatformPixels(premultipliedRGBA: Data([50, 100, 200, 255, 10, 20, 40, 128]))
        return try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: pixels)).storage.identity
    }

    func testThePlatformConvertsALoomPicture() throws {
        let native = try picture(), same = try sameInRGBA()
        XCTAssertEqual(platform.image(native)?.pixels, platform.image(same)?.pixels)
        XCTAssertEqual(try XCTUnwrap(platform.pngData(native)), platform.pngData(same))
        XCTAssertEqual(try XCTUnwrap(platform.tiffData(native)), platform.tiffData(same))
        XCTAssertEqual(try XCTUnwrap(platform.jpegData(native, quality: 0.8)), platform.jpegData(same, quality: 0.8))
        XCTAssertEqual(try XCTUnwrap(platform.jpegData(native, quality: 0.8, preservingColorProfile: true)), platform.jpegData(same, quality: 0.8, preservingColorProfile: true))
        XCTAssertEqual(try XCTUnwrap(platform.jpegData(native, quality: 0.8, maximumPixelSize: 1)), platform.jpegData(same, quality: 0.8, maximumPixelSize: 1))
        XCTAssertEqual(try XCTUnwrap(platform.imageData(native, typeIdentifier: "public.png")), platform.pngData(same))
        XCTAssertEqual(try XCTUnwrap(platform.averageColor(of: native, in: .sRGB)), platform.averageColor(of: same, in: .sRGB))
    }

    func testChannelsMoveForEverySizeAndRowPadding() throws {
        var seed: UInt64 = 7
        func byte() -> UInt8 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return UInt8(truncatingIfNeeded: seed >> 33)
        }
        for width in [1, 2, 3, 4, 5, 8, 31, 257] {
            for height in [1, 2, 7] {
                for padding in [0, 1, 4, 13] {
                    for spare in [0, 9] {
                        let stride = width * 4 + padding
                        let source = (0 ..< stride * height + spare).map { _ in byte() }
                        let image = try XCTUnwrap(LoomPixelImage(width: width, height: height, bytesPerRow: stride, pixels: source))
                        var swapped: [UInt8] = [], tight: [UInt8] = []
                        for row in 0 ..< height {
                            for pixel in (0 ..< width).map({ row * stride + $0 * 4 }) {
                                swapped += [source[pixel + 2], source[pixel + 1], source[pixel], source[pixel + 3]]
                                tight += source[pixel ..< pixel + 4]
                            }
                        }
                        let converted = PlatformImage(image)
                        XCTAssertEqual(converted.pixels?.premultipliedRGBA, Data(swapped), "\(width)x\(height) \(padding) \(spare)")
                        let back = try XCTUnwrap(converted.cgImage)
                        XCTAssertEqual(back.pixels, tight, "\(width)x\(height) \(padding) \(spare)")
                        XCTAssertEqual(back.bytesPerRow, width * 4)
                    }
                }
            }
        }
    }
}
#endif
