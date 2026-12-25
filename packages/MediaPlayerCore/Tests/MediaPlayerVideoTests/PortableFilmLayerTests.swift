import Foundation
import LoomCore
import LoomUI
import MediaDecodeXPC
@testable import MediaPlayerVideo
import PlatformServices
import XCTest

final class PortableFilmLayerTests: XCTestCase {
    private final class Film: PlatformMediaDecoding {
        let frames = 30
        var rate: Int32 = 30
        var transform = AffineTransform()
        var isDamaged = false
        let lock = NSLock()
        private var counted = 0
        var decoded: Int { lock.withLock { counted } }

        static func level(_ index: Int) -> UInt8 { UInt8(40 + index * 5) }

        private final class Pictures: PlatformMediaPictureReader {
            let film: Film
            var index = 0
            init(_ film: Film) { self.film = film }

            func seek(to time: PlatformVideoTime) -> Bool {
                index = min(film.frames - 1, Int(time.seconds * Double(film.rate) + 0.001))
                return true
            }

            func read() -> PlatformMediaRead<PlatformMediaPicture> {
                guard index < film.frames, let time = PlatformVideoTime(ticks: Int64(index), timescale: film.rate) else { return .ended }
                film.lock.withLock { film.counted += 1 }
                defer { index += 1 }
                let luma = (0 ..< 32).map { $0 == 0 ? 235 : Film.level(index) }
                guard let buffer = MediaPlaneBuffer(format: .fullRange, width: 8, height: 4, bytes: luma + [UInt8](repeating: 128, count: 16)),
                      let frame = PlatformVideoFrame(width: 8, height: 4, look: .init(isFullRange: true), original: buffer, planes: { luma + [UInt8](repeating: 128, count: 16) }) else { return .failed }
                return .next(PlatformMediaPicture(frame: frame, time: time))
            }
        }

        func contents(of url: URL) -> PlatformMediaContents? {
            guard !isDamaged, let start = PlatformVideoTime(ticks: 0, timescale: rate), let duration = PlatformVideoTime(ticks: Int64(frames), timescale: rate) else { return nil }
            return PlatformMediaContents(duration: duration, picture: .init(start: start, duration: duration, size: CGSize(width: 8, height: 4), transform: transform, frameRate: Double(rate)))
        }

        func openPictures(of url: URL) -> PlatformMediaPictureReader? { Pictures(self) }
        func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? { nil }
    }

    private let url = URL(fileURLWithPath: "/film.mp4"), film = Film(), window = LoomPlatformWindow(size: CGSize(width: 200, height: 100))
    private let host = LoomHostView(frame: CGRect(x: 0, y: 0, width: 80, height: 80))

    override func setUp() {
        window.root.addSubview(host)
        PortableFilmLayer.install(decoder: film)
    }

    override func tearDown() { PortableMediaPlayers.install(nil) }

    private func run(_ seconds: Double = 5, until done: () -> Bool = { false }) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002)) }
    }

    private func shown(_ layer: SimpleLayer) -> Int? { layer.picture.flatMap { picture in (0 ..< film.frames).first { Film.level($0) == picture.pixels[4 * (picture.width + 1)] } } }

    private func open(_ platform: PlatformServicing = Platform.headless()) throws -> (player: PlatformMediaPlayer, layer: PortableFilmLayer) {
        let player = try XCTUnwrap(platform.makeMediaPlayer()), layer = try XCTUnwrap((player.videoLayer as? LoomHostLayer)?.appKitLayer as? PortableFilmLayer)
        layer.frame = CGRect(x: 0, y: 0, width: 80, height: 80)
        host.layer?.addSublayer(layer)
        return (player, layer)
    }

    func testTheFirstPictureThenThePictureOfEveryTimeAreInTheLayer() throws {
        let (player, layer) = try open()
        XCTAssertFalse(player.isLoaded)
        player.load(.url(url))
        run { shown(layer) != nil }
        XCTAssertEqual(shown(layer), 0)
        XCTAssertEqual(layer.picture?.pixels.prefix(8), [235, 235, 235, 255, 40, 40, 40, 255])
        player.play()
        var pictures: [Int] = []
        run(10) {
            if let index = shown(layer), index != pictures.last { pictures.append(index) }
            return !player.isPlaying && pictures.last == 29
        }
        XCTAssertEqual(pictures.last, 29)
        XCTAssertEqual(pictures, pictures.sorted())
        XCTAssertEqual(pictures.first, 0)
    }

    func testAPauseKeepsItsPictureAndASeekShowsThatOfItsTime() throws {
        let (player, layer) = try open()
        player.load(.url(url))
        run { shown(layer) != nil }
        player.play()
        run { player.currentTime > 0.2 }
        player.pause()
        let time = player.currentTime, wanted = Int(time * 30 + 0.03)
        run { shown(layer) == wanted }
        run(0.15)
        XCTAssertEqual(shown(layer), wanted)
        XCTAssertEqual(player.currentTime, time)
        var isDone = false
        player.seek(to: 0.7, tolerance: 0) { isDone = $0 }
        run { isDone }
        run { shown(layer) == 21 }
        XCTAssertEqual(shown(layer), 21)
        player.clear()
        run { layer.picture == nil }
        XCTAssertNil(layer.picture)
    }

    func testFitFillAndANewSize() throws {
        let (player, layer) = try open()
        player.load(.url(url))
        run { layer.picture != nil }
        XCTAssertEqual(layer.pictureFrame, CGRect(x: -40, y: 0, width: 160, height: 80))
        player.setAspectFill(false)
        XCTAssertEqual(layer.pictureFrame, CGRect(x: 0, y: 20, width: 80, height: 40))
        layer.frame = CGRect(x: 0, y: 0, width: 40, height: 80)
        XCTAssertEqual(layer.pictureFrame, CGRect(x: 0, y: 30, width: 40, height: 20))
        XCTAssertTrue(layer.masksToBounds)
    }

    func testATurnedFilmStandsUpright() throws {
        for (transform, corner) in [(AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 0, tY: 0), 3), (AffineTransform(m11: -1, m12: 0, m21: 0, m22: -1, tX: 0, tY: 0), 31), (AffineTransform(m11: 0, m12: -1, m21: 1, m22: 0, tX: 0, tY: 0), 28)] {
            film.transform = transform
            let (player, layer) = try open()
            player.load(.url(url))
            run { layer.picture != nil }
            let picture = try XCTUnwrap(layer.picture)
            XCTAssertEqual([picture.width, picture.height], corner == 31 ? [8, 4] : [4, 8])
            XCTAssertEqual((0 ..< 32).firstIndex { picture.pixels[$0 * 4] == 235 }, corner)
            player.clear()
        }
    }

    func testALoopStartsItsPartAgain() throws {
        let player = try XCTUnwrap(Platform.headless().makeLoopingVideoPlayer(url: url, range: PlatformMediaRange(start: 0.5, duration: 0.2)))
        let layer = try XCTUnwrap(player.videoLayer as? PortableFilmLayer)
        layer.frame = CGRect(x: 0, y: 0, width: 80, height: 80)
        host.layer?.addSublayer(layer)
        player.play()
        var pictures: [Int] = []
        run {
            if let index = shown(layer), index != pictures.last { pictures.append(index) }
            return pictures.filter { $0 == 15 }.count > 3
        }
        XCTAssertGreaterThan(pictures.filter { $0 == 15 }.count, 3)
        XCTAssertTrue(pictures.drop { $0 < 15 }.allSatisfy { (15 ... 21).contains($0) }, "\(pictures)")
        player.invalidate()
    }

    func testAFailedFilmShowsNothing() throws {
        film.isDamaged = true
        let (player, layer) = try open()
        player.load(.url(url))
        player.play()
        run { !player.isPlaying }
        XCTAssertFalse(player.isPlaying)
        XCTAssertNil(layer.picture)
    }

    func testOutOfSightNothingIsDecodedAndTheRightPictureComesBackFirst() throws {
        let elsewhere = CGRect(x: 0, y: 300, width: 80, height: 80), here = host.frame
        let ways: [(hide: (PortableFilmLayer) -> Void, show: (PortableFilmLayer) -> Void)] = [
            ({ _ in self.window.isVisible = false }, { _ in self.window.isVisible = true }),
            ({ $0.isHidden = true }, { $0.isHidden = false }),
            ({ _ in self.host.isHidden = true }, { _ in self.host.isHidden = false }),
            ({ _ in self.host.frame = elsewhere }, { _ in self.host.frame = here }),
            ({ $0.removeFromSuperlayer() }, { self.host.layer?.addSublayer($0) }),
        ]
        window.root.masksToBounds = true
        film.rate = 10
        for (index, way) in ways.enumerated() {
            let (player, layer) = try open()
            player.load(.url(url))
            run { layer.picture != nil }
            player.play()
            run { player.currentTime > 0.1 }
            way.hide(layer)
            run { layer.picture == nil }
            XCTAssertNil(layer.picture, "\(index)")
            let count = film.decoded, time = player.currentTime
            run { player.currentTime > time + 0.1 }
            XCTAssertEqual(film.decoded, count, "\(index)")
            way.show(layer)
            run { layer.picture != nil }
            let first = try XCTUnwrap(shown(layer), "\(index)")
            XCTAssertGreaterThanOrEqual(Double(first) / 10, time, "\(index)")
            player.clear()
            run { layer.picture == nil }
            layer.removeFromSuperlayer()
        }
    }

    func testAPauseOutOfSightHasItsPictureReady() throws {
        film.rate = 10
        let (player, layer) = try open()
        player.load(.url(url))
        run { layer.picture != nil }
        player.play()
        run { player.currentTime > 0.1 }
        window.isVisible = false
        run { layer.picture == nil }
        XCTAssertNil(layer.picture)
        player.pause()
        run { layer.picture != nil }
        XCTAssertEqual(shown(layer), Int(player.currentTime * 10 + 0.01))
    }

    func testABufferTurnedBeforeItsColoursAreMadeGivesTheSamePicture() throws {
        for format in [MediaPlaneBuffer.Format.videoRange, .fullRange, .videoRangeAlpha] {
            let count = MediaPlaneBuffer.byteCount(format, width: 70, height: 6)
            let buffer = try XCTUnwrap(MediaPlaneBuffer(format: format, width: 70, height: 6, bytes: (0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 37 ^ $0 >> 3) }))
            buffer.color = MediaPlaneBuffer.Color(matrix: 2, primaries: 1, transfer: 1)
            for quarters in 0 ... 3 {
                let turned = try XCTUnwrap(buffer.turned(quarters: quarters)), wanted = PortableSampleVideoLayer.turned(buffer.bgra(), width: 70, height: 6, by: quarters)
                XCTAssertEqual([turned.width, turned.height], [wanted.width, wanted.height])
                XCTAssertEqual(turned.bgra(), wanted.pixels, "\(format) \(quarters)")
            }
        }
        XCTAssertNil(MediaPlaneBuffer(format: .fullRange, width: 3, height: 2, bytes: [UInt8](repeating: 0, count: 10))?.turned(quarters: 1))
    }

    func testAFrameWithoutItsOriginalHasTheSameColours() throws {
        let luma = (0 ..< 32).map { UInt8(16 + $0 * 6) }, blue = (0 ..< 8).map { UInt8(60 + $0 * 17) }, red = (0 ..< 8).map { UInt8(200 - $0 * 13) }
        for (matrix, isFullRange) in [(PlatformVideoFrame.Matrix.bt601, false), (.bt709, false), (.bt601, true), (.bt709, true)] {
            let frame = try XCTUnwrap(PlatformVideoFrame(width: 8, height: 4, look: .init(matrix: matrix, isFullRange: isFullRange), planes: luma + blue + red))
            let buffer = try XCTUnwrap(MediaPlaneBuffer(format: isFullRange ? .fullRange : .videoRange, width: 8, height: 4, bytes: luma + zip(blue, red).flatMap { [$0, $1] }))
            buffer.color.matrix = matrix == .bt709 ? 2 : 1
            for (one, other) in zip(frame.bgra, buffer.bgra()) { XCTAssertEqual(Int(one), Int(other), accuracy: 1) }
        }
    }
}
