#if os(macOS)
import Cocoa
import LoomAppKit
#endif
import XCTest
import ColorPalette
import Colors
import LoomUI
import TelegramTheme
import ThemeSettings

enum StoriesTestTheme {
    #if os(macOS)
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 24, height: 24))
        image.lockFocus()
        PlatformColor.black.nsColor.setFill()
        NSRect(x: 2, y: 2, width: 20, height: 20).fill()
        image.unlockFocus()
        return image
    }()
    #endif

    private static func themeImage() -> LoomImage {
        #if os(macOS)
        LoomImage(StoriesTestTheme.image)
        #else
        LoomImage(size: CGSize(width: 24, height: 24))
        #endif
    }

    private static let installed: Void = {
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in themeImage() },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() {
        #if os(macOS)
        _ = (NSApplication.shared, installed)
        #else
        _ = installed
        #endif
    }
}

#if os(macOS)
extension XCTestCase {
    @discardableResult func show(_ view: NSView, style: NSWindow.StyleMask = .titled) -> NSWindow {
        let window = NSWindow(contentRect: view.bounds, styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        addTeardownBlock { window.contentView = nil; window.close() }
        return window
    }
}
#endif
