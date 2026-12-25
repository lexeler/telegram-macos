import Foundation
@testable import PlatformServices
import XCTest

final class PortableMediaPlayersTests: XCTestCase {
    private final class Surface: PlatformVideoSurface {
        func show(_ frame: PlatformVideoFrame) {}
        func clear() {}
    }

    private final class Decoder: PlatformMediaDecoding {
        func contents(of url: URL) -> PlatformMediaContents? { nil }
        func openPictures(of url: URL) -> PlatformMediaPictureReader? { nil }
        func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? { nil }
    }

    func testAPlatformWithoutPlayersOfItsOwnGetsTheInstalledOnes() throws {
        defer { PortableMediaPlayers.install(nil) }
        let platform = Platform.headless(), url = URL(fileURLWithPath: "/film")
        XCTAssertNil(platform.makeMediaPlayer())
        XCTAssertNil(platform.makeLoopingVideoPlayer(url: url, range: nil))
        PortableMediaPlayers.install(PortableMediaPlayers(decoder: Decoder(), makeSurface: { Surface() }))
        let one = try XCTUnwrap(platform.makeMediaPlayer()), other = try XCTUnwrap(platform.makeMediaPlayer())
        XCTAssertTrue(one.videoLayer is Surface)
        XCTAssertFalse(one.videoLayer === other.videoLayer)
        XCTAssertTrue(platform.makeLoopingVideoPlayer(url: url, range: nil)?.videoLayer is Surface)
        PortableMediaPlayers.install(nil)
        XCTAssertNil(platform.makeMediaPlayer())
    }

    func testTheRulesOfBothPlayers() {
        typealias Rules = PlatformMediaPlaybackRules
        XCTAssertEqual([1.5, -0.1, .nan, .infinity].map(Rules.time), [1.5, 0, 0, 0])
        XCTAssertEqual([0.2, 0, -1, .nan, .infinity].map(Rules.tolerance), [0.2, 0, 0, 0, .infinity])
        XCTAssertEqual([0.5, 0.001, -1, .nan].map(Rules.interval), [0.5, 1.0 / 120, 1.0 / 120, 1])
        XCTAssertEqual([true, false].map(Rules.gravity), [.resizeAspectFill, .resizeAspect])
    }
}
