import Colors
import ColorPalette
import FoundationUtils
import InAppSettings
import LoomCore
import LoomUI
import PlatformServices
import Strings
import TelegramTheme
import ThemeSettings

enum ThemeBootstrap {
    private static let installed: Void = {
        System.updateScaleFactor(2)
        let pixels = LoomPixelImage(width: 16, height: 16, bytesPerRow: 64, pixels: [UInt8](repeating: 255, count: 16 * 16 * 4))!
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in LoomImage(pixels, size: CGSize(width: 16, height: 16)) },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }))
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() { _ = installed }
}
