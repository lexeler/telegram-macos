import Foundation
import InputDataUI
import Localization
import LoomUI
import TelegramTheme

public final class NewerProfileMessage {
    public static let title = "AppDelegate.NewerData", info = "AppDelegate.NewerDataInfo"
    public static var text: String { [title, info].map { _NSLocalizedString($0) }.joined(separator: " ") }

    public let window: PortableWindow

    public init(size: CGSize) {
        StartTheme.install { .standart }
        let libraries = StartLibraries.registry { _, _ in nil }, window = PortableWindow(size: size)
        let environment = LoomUIEnvironment {
            var context = LoomUIContext(theme: AppTheme.loomTheme(theme), localize: _NSLocalizedString)
            context.libraries = libraries
            return context
        }
        self.window = window
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [unowned window] in window }, loomEnvironment: { _ in environment }))
        window.makeKeyAndOrderFront(nil)
        LoomAppUI.info(_NSLocalizedString(Self.info), title: _NSLocalizedString(Self.title), ok: _NSLocalizedString("AppDelegate.Quit"), for: window, closed: { [weak window] _ in window?.close() })
    }
}
