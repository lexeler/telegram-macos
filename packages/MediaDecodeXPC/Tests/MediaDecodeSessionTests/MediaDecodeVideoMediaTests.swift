#if os(Linux)
import Foundation
import IsolatedProcess
import MediaDecodeValidation
import PlatformServices
import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeVideoMediaTests: XCTestCase {
    private let platform = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()))
    private lazy var client: MediaDecodeClient = {
        let service = platform.isolatedService(.mediaDecode)
        return MediaDecodeClient { service }
    }()
    private lazy var media = MediaDecodeVideoMedia(client: client)

    private let sticker = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Playback/tests/media/sticker.webm").path

    private func file(_ data: Data, _ type: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(type)
        try data.write(to: url)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url.path
    }

    private func film() throws -> String { try file(MediaDecodeProcessTests.film, "webm") }

    private func decoded(_ path: String) throws -> [[UInt8]] {
        let source = try XCTUnwrap(MediaDecodeFile(path: path))
        let stream = try XCTUnwrap(MediaDecodeWaiter.value {
            self.client.open(input: MediaDecodeFileInput(source), size: source.size, identity: source.key, audio: false, hardware: false, completion: $0)
        })
        let cursor = MediaDecodeCursor(stream)
        var pictures: [[UInt8]] = []
        while case let .next(shot) = cursor.read() {
            var bytes = try XCTUnwrap(shot.frame.pixels.native).bgra()
            for start in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(start, start + 2) }
            pictures.append(bytes)
        }
        return pictures
    }

    private func bytes(_ image: PlatformImage?) -> [UInt8]? { image?.pixels.map { [UInt8]($0.premultipliedRGBA) } }

    private func reader(_ path: String, fps: Int) throws -> PlatformVideoFrameReader {
        try XCTUnwrap(media.makeFrameReader(path: path, pathExtension: "mp4", targetFps: fps))
    }

    private func preview(_ path: String, at seconds: Double = 0, within side: CGFloat = 1024,
                         source: (() -> PlatformVideoByteSource?)? = nil) -> PlatformImage? {
        media.previewImage(path: path, pathExtension: "mp4", maximumSize: CGSize(width: side, height: side), seconds: seconds, openByteSource: source)
    }

    func testAVideoStickerKeepsItsTransparencyInEveryFrame() throws {
        let expected = try decoded(sticker), reader = try reader(sticker, fps: 30)
        XCTAssertEqual([expected.count, reader.frameCount], [30, 30])
        for index in 0 ..< 30 {
            let image = try XCTUnwrap(reader.image(at: index))
            XCTAssertEqual([image.width, image.height], [101, 75])
            XCTAssertEqual(bytes(image), expected[index], "frame \(index)")
        }
        let middle = try XCTUnwrap(bytes(reader.image(at: 15)))
        XCTAssertEqual(middle, expected[15])
        let pixels = stride(from: 0, to: middle.count, by: 4).map { Array(middle[$0 ..< $0 + 4]) }
        XCTAssertTrue(pixels.contains([0, 0, 0, 0]) && pixels.contains { $0[3] == 128 } && pixels.contains { $0[3] == 255 })
        XCTAssertTrue(pixels.allSatisfy { $0[0] <= $0[3] && $0[1] <= $0[3] && $0[2] <= $0[3] })
        XCTAssertEqual(bytes(preview(sticker)), expected[0])
    }

    func testFramesFollowTheRateOfTheCaller() throws {
        let film = try film(), expected = try decoded(film)
        XCTAssertEqual(Set(expected).count, 10)
        let fast = try reader(film, fps: 30)
        XCTAssertEqual(fast.frameCount, 30)
        for index in [0, 1, 2, 3, 8, 29, 4, 4, 0, 27] { XCTAssertEqual(bytes(fast.image(at: index)), expected[index / 3], "\(index)") }
        let slow = try reader(film, fps: 5)
        XCTAssertEqual(slow.frameCount, 5)
        for (index, shown) in [(2, 4), (4, 8), (100, 9), (1, 2)] { XCTAssertEqual(bytes(slow.image(at: index)), expected[shown], "\(index)") }
    }

    func testAPreviewShowsThePictureOfItsTimeWithinTheAskedSize() throws {
        let film = try film(), expected = try decoded(film)
        for (seconds, shown) in [(0.0, 0), (0.55, 5), (0.2, 2), (9.0, 9)] { XCTAssertEqual(bytes(preview(film, at: seconds)), expected[shown], "\(seconds)") }
        let small = try XCTUnwrap(preview(film, within: 8))
        XCTAssertEqual([small.width, small.height], [8, 8])
        XCTAssertEqual(preview(film, within: 0)?.width, 16)
    }

    func testAProtectedFileIsReadThroughItsByteSource() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: sticker)), expected = try decoded(sticker)
        let lock = NSLock()
        var asked = 0
        let source: () -> PlatformVideoByteSource? = {
            PlatformVideoByteSource(size: Int64(data.count)) { offset, count in
                lock.withLock { asked += 1 }
                return data.subdata(in: Int(offset) ..< min(data.count, Int(offset) + count))
            }
        }
        XCTAssertEqual(bytes(preview("/nowhere/sticker", source: source)), expected[0])
        let frames = try XCTUnwrap(media.makeFrameReader(path: "/nowhere/sticker", pathExtension: "mp4", targetFps: 30, openByteSource: source))
        XCTAssertEqual(bytes(frames.image(at: 7)), expected[7])
        XCTAssertGreaterThan(lock.withLock { asked }, 0)
        XCTAssertNil(preview("/nowhere/sticker", source: { nil }))
        XCTAssertNil(preview("/nowhere/sticker", source: { PlatformVideoByteSource(size: 100) { _, _ in nil } }))
    }

    func testAnMP4StickerHasFramesAndASize() throws {
        let movie = try file(MediaDecodeProcessTests.movie, "mp4")
        let size = try XCTUnwrap(media.sizeAndDuration(path: movie))
        let reader = try reader(movie, fps: 30)
        let first = try XCTUnwrap(reader.image(at: 0))
        XCTAssertEqual([CGFloat(first.width), CGFloat(first.height)], [size.size.width, size.size.height])
        XCTAssertEqual(reader.frameCount, max(1, Int(size.duration * 30)))
        XCTAssertEqual(bytes(preview(movie)), bytes(first))
        let film = try XCTUnwrap(media.sizeAndDuration(path: try film()))
        XCTAssertEqual(film.size, CGSize(width: 16, height: 16))
        XCTAssertEqual(film.duration, 1, accuracy: 1e-6)
    }

    func testATurnedOrStretchedFilmIsShownAsItIsMeantToBeSeen() throws {
        let films: [(matrix: [Double], pixels: [Int32], shown: [Int])] = [([0, 1, -1, 0], [1, 1], [8, 16]), ([1, 0, 0, 1], [2, 1], [32, 8])]
        for film in films {
            let path = try file(MediaDecodeProcessTests.movie(film.matrix, pixels: film.pixels), "mp4")
            let size = try XCTUnwrap(media.sizeAndDuration(path: path)).size
            XCTAssertEqual([Int(size.width), Int(size.height)], film.shown)
            for image in [preview(path), try reader(path, fps: 30).image(at: 0)] { XCTAssertEqual(image.map { [$0.width, $0.height] }, film.shown) }
        }
    }

    func testWhatCannotBeReadHasNoPictureAndNoReader() throws {
        for path in ["/nowhere/sticker.webm", try file(Data(repeating: 7, count: 4096), "webm")] {
            XCTAssertNil(preview(path))
            XCTAssertNil(media.makeFrameReader(path: path, pathExtension: "webm", targetFps: 30))
            XCTAssertNil(media.sizeAndDuration(path: path))
        }
        XCTAssertNil(media.makeFrameReader(path: sticker, pathExtension: "webm", targetFps: 0))
        XCTAssertNil(media.makeFrameWriter(url: URL(fileURLWithPath: "/nowhere/film.mp4"), size: CGSize(width: 16, height: 16), fps: 30))
    }

    func testADecodedSampleGivesItsPicture() throws {
        let surface = try XCTUnwrap(MediaPlaneBuffer(format: .videoRangeAlpha, width: 2, height: 2, bytes: [235, 235, 16, 16, 128, 128, 255, 0, 128, 255]))
        let sample = MediaDecodeSampleBuffer(.video(surface), position: .zero, duration: .zero)
        XCTAssertEqual(bytes(media.image(fromSampleBuffer: sample)), [255, 255, 255, 255, 0, 0, 0, 0, 0, 0, 0, 128, 0, 0, 0, 255])
        XCTAssertNil(media.image(fromSampleBuffer: NSObject()))
    }
}
#endif
