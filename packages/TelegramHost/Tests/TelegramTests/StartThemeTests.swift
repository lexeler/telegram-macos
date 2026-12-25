import ColorPalette
import Colors
import PlatformServices
import SwiftSignalKit
import TelegramTheme
import ThemeSettings
import XCTest
@testable import TelegramStart

final class StartThemeTests: XCTestCase {
    private final class Desktop: PlatformAppearanceSource, PlatformAccentSource {
        let effectiveAppearance = PlatformAppearance.dark
        var platformAccentColor: PlatformDeviceRGBA? { didSet { handler?() } }
        private var handler: (() -> Void)?

        init(_ color: PlatformDeviceRGBA) { platformAccentColor = color }

        func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation {
            self.handler = handler
            return PlatformBlockObservation { [weak self] in self?.handler = nil }
        }
    }

    private let red: PlatformDeviceRGBA = (red: 1, green: 0, blue: 0, alpha: 1), blue: PlatformDeviceRGBA = (red: 0, green: 0, blue: 1, alpha: 1)
    private let previous = Platform.current

    override func tearDown() {
        Platform.install(previous)
        setDefaultTheme()
    }

    private func accents(of palette: ColorPalette, after change: PlatformDeviceRGBA) -> [UInt32] {
        let desktop = Desktop(red)
        Platform.install(Platform.headless(appearance: desktop))
        StartTheme.install { .standart }
        let following = StartTheme.follow(.single(ThemePaletteSettings.defaultTheme.withUpdatedPalette(palette)))
        defer { following.dispose() }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        let first = theme.colors.accent.argb
        desktop.platformAccentColor = change
        for _ in 0 ..< 50 where theme.colors.accent.argb == first { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        return [first, theme.colors.accent.argb]
    }

    func testTheSystemThemeFollowsTheAccentColourOfTheDesktop() {
        XCTAssertEqual(accents(of: systemPalette, after: blue), [0xffff0000, 0xff0000ff])
    }

    func testAnotherThemeKeepsItsAccentColour() {
        let accent = dayClassicPalette.accent.argb
        XCTAssertEqual(accents(of: dayClassicPalette, after: blue), [accent, accent])
    }
}
