@testable import ClientApp
import ColorPalette
import Foundation
import LoomCore
import PlatformServices
import Svg
import ThemeSettings
import XCTest

final class ClientBackdropTests: XCTestCase {
    private let pane = CGRect(x: 0, y: 0, width: 700, height: 576)

    override func setUp() { Platform.install(Platform.headless()) }

    override func tearDown() {
        Screen.theme = nil
        Screen.colors = nil
    }

    func testTheBuiltInPatternIsMixedInOnALightThemeAndCutOutOnADarkOne() throws {
        let light = try XCTUnwrap(ClientBackdrop.builtin(isDark: false).pattern), dark = try XCTUnwrap(ClientBackdrop.builtin(isDark: true).pattern)
        XCTAssertEqual([light.blends, dark.blends], [true, false])
        XCTAssertEqual([light.opacity, dark.opacity], [0.5, 1])
        XCTAssertNotNil(WallpaperPattern.blend)
        for pattern in [light, dark] {
            let tiles = pattern.tiles(BuiltinWallpaper.size, in: pane)
            XCTAssertGreaterThan(tiles.count, 1)
            XCTAssertEqual(tiles.map(\.minX), tiles.indices.map { CGFloat($0) * tiles[0].width })
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(tiles.last).maxX, pane.maxX)
            XCTAssertTrue(tiles.allSatisfy { $0.maxY == pane.maxY && $0.minY <= pane.minY })
        }
    }

    func testTheChosenThemeAndBackgroundReachTheChat() throws {
        let sample = try SampleApp(self), appearance = sample.app.appearance
        func pick(_ theme: ColorPalette, _ wallpaper: Wallpaper? = nil) -> ClientBackdrop {
            XCTAssertTrue(appearance.pick(theme.name, confirmed: true))
            if let wallpaper { appearance.update { $0.updateWallpaper { $0.withUpdatedWallpaper(wallpaper) } } }
            return ClientBackdrop.current
        }
        XCTAssertEqual(pick(dayClassicPalette, .builtin), .builtin(isDark: false))
        XCTAssertEqual(pick(nightAccentPalette, .builtin), .builtin(isDark: true))
        XCTAssertNotEqual(ClientBackdrop.builtin(isDark: false), .builtin(isDark: true))
        XCTAssertEqual(pick(nightAccentPalette, .color(0xff7a_9cc6)), ClientBackdrop([0x7a9cc6]))
        XCTAssertEqual(pick(dayClassicPalette, .gradient(nil, [0x3a7bd5, 0xf2c94c], 45)), ClientBackdrop([0x3a7bd5, 0xf2c94c], rotation: 45))
        let plain = pick(nightAccentPalette, Wallpaper.none)
        XCTAssertEqual([plain.colors.count, plain.pattern == nil ? 0 : 1], [1, 0])
    }

    func testTheStagedPatternHasInk() throws {
        _ = try SampleApp(self)
        let file = try XCTUnwrap(ClientBackdrop.folder).appendingPathComponent(BuiltinWallpaper.file)
        let image = try XCTUnwrap(createSvgImageNano(Data(contentsOf: file), BuiltinWallpaper.size, nil))
        XCTAssertEqual([image.width, image.height], [400, 800])
        let inks = stride(from: 3, to: image.pixels.count, by: 4).map { image.pixels[$0] }
        XCTAssertTrue(inks.contains(0) && inks.contains { $0 > 200 })
    }
}
