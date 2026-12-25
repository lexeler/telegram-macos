import Foundation
import InAppSettings
import LoomUI
import SwiftSignalKit
import TelegramTheme
import ThemeSettings

enum StartTheme {
    static func install(liteMode: @escaping () -> LiteMode) {
        TelegramThemeHooks.install(TelegramThemeHooks(image: { TelegramVectorIcons.named($0.rawValue) ?? LoomImage(size: CGSize(width: 1, height: 1)) }, icons: generateIcons(from:bubbled:),
                                                      setDefaultTheme: setDefaultTheme(for:), liteMode: liteMode, darkAppearance: { theme }))
        setDefaultTheme()
    }

    static func follow(_ settings: Signal<ThemePaletteSettings, NoError>) -> Disposable {
        resolvedThemeInputs(settings: settings, backingScale: .single(System.backingScale), systemColors: systemThemeColorsSignal()).start(next: { settings, scale in
            telegramUpdateTheme(updateTheme(with: settings, resolvedSystemPalette: settings.palette, scaleFactor: scale), animated: false)
        })
    }
}
