import Foundation
import InAppSettings
import LocalAnimations
import LoomUI
import TelegramContext
import TelegramTheme

enum StartTheme {
    static let menuIcons = MenuIconFrames()

    static func install(liteMode: @escaping () -> LiteMode) {
        TelegramThemeHooks.install(TelegramThemeHooks(image: { TelegramVectorIcons.named($0.rawValue) ?? LoomImage(size: CGSize(width: 1, height: 1)) }, icons: generateIcons(from:bubbled:),
                                                      setDefaultTheme: setDefaultTheme(for:), liteMode: liteMode, darkAppearance: { theme }))
        LoomImageNames.named = TelegramVectorIcons.bundledNamed
        setDefaultTheme()
    }
}
