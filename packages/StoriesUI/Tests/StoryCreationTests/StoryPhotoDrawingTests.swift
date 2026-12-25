import Colors
import Foundation
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import StoryCreation

final class StoryPhotoDrawingTests: XCTestCase {
    private func picture(_ size: CGSize, _ color: (CGFloat, CGFloat, CGFloat)) throws -> PlatformImage {
        let fill = Platform.current.pictures.color(PlatformColor(red: color.0, green: color.1, blue: color.2))
        return try XCTUnwrap(Platform.current.pictures.renderer(managesColor: true).image(fill, in: CGRect(origin: .zero, size: size)))
    }

    private func pixel(_ image: PlatformImage, _ x: Int, _ y: Int) throws -> [Int] {
        let bytes = try XCTUnwrap(image.pixels(width: image.width, height: image.height, colorSpace: .sRGB)).premultipliedRGBA
        let start = bytes.startIndex + (y * image.width + x) * 4
        return bytes[start ..< start + 3].map(Int.init)
    }

    func testAPhotoLosesItsColourWithoutSaturation() throws {
        let photo = try picture(CGSize(width: 90, height: 160), (0.8, 0.3, 0.2))
        let plain = try pixel(XCTUnwrap(StoryCreationRendering.photo(photo, adjustments: .init())), 45, 80)
        XCTAssertGreaterThan(plain[0] - plain[2], 100)
        var adjustments = StoryCreationDrafts.Adjustments()
        adjustments.colors = StoryCreationColorSettings()
        adjustments.colors?.values["saturation"] = -1
        let grey = try pixel(XCTUnwrap(StoryCreationRendering.photo(photo, adjustments: adjustments)), 45, 80)
        XCTAssertLessThanOrEqual(try XCTUnwrap(grey.max()) - XCTUnwrap(grey.min()), 2)
    }

    func testAWidePhotoIsShownWholeOnItsOwnColours() throws {
        let photo = try picture(CGSize(width: 320, height: 180), (0.1, 0.4, 0.9))
        XCTAssertNil(StoryCreationFraming.forImport(try picture(CGSize(width: 90, height: 160), (1, 1, 1))))
        var adjustments = StoryCreationDrafts.Adjustments()
        adjustments.framing = try XCTUnwrap(StoryCreationFraming.forImport(photo))
        let story = try XCTUnwrap(StoryCreationRendering.photo(photo, adjustments: adjustments))
        XCTAssertEqual(story.width, 320)
        XCTAssertEqual(Double(story.height), 320 * 16 / 9, accuracy: 1)
        let middle = try pixel(story, 160, story.height / 2)
        for y in [4, story.height - 5] {
            for (above, photo) in zip(try pixel(story, 160, y), middle) { XCTAssertEqual(above, photo, accuracy: 3) }
        }
    }

    func testTheHistogramCountsEveryPixelOnce() throws {
        let bins = try XCTUnwrap(StoryImageHistograms.bins(of: picture(CGSize(width: 64, height: 64), (1, 0, 0))))
        XCTAssertEqual(bins.map { $0.reduce(0, +) }, Array(repeating: 64 * 64, count: 4))
        XCTAssertEqual(bins[1][47], 64 * 64)
        XCTAssertEqual(bins[2][0], 64 * 64)
        XCTAssertEqual(bins[3][0], 64 * 64)
    }

    func testACollageIsWrittenInTheSizeOfAStory() throws {
        #if !os(macOS)
        let previous = LoomPictureBackends.current, backend = FilledInkBackend()
        LoomPictureBackends.current = backend
        defer { LoomPictureBackends.current = previous }
        #endif
        let photo = try picture(CGSize(width: 40, height: 40), (0.2, 0.8, 0.4))
        let tile = StoryCollageTile(file: .temporary("jpg"), poster: photo)
        let collage = StoryPhotoCollage(rows: [1, 1])
        XCTAssertNil(collage.write([tile]))
        let written = try XCTUnwrap(collage.write([tile, tile]))
        XCTAssertEqual(try Data(contentsOf: written.url).prefix(2), Data([0xff, 0xd8]))
        #if !os(macOS)
        XCTAssertEqual(backend.sizes, [CGSize(width: 1080, height: 1920)])
        #endif
    }
}

#if !os(macOS)
private final class FilledInkBackend: LoomInkBackend {
    var sizes: [CGSize] = []

    func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }

    func image(of scene: LoomInkScene, width: Int, height: Int, space: LoomColorSpace?, over previous: LoomPixelImage?) -> LoomPixelImage? {
        sizes.append(CGSize(width: width, height: height))
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 255, count: width * height * 4))
    }

    func draw(_ scene: LoomInkScene, in context: LoomDrawingContext, dirtyRect: CGRect) -> Bool { false }
}
#endif
