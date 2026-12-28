#if os(Linux) || os(Windows)
import Foundation

extension TelegramStart {
    public static func keepSwiftPagesUnlessChosen() {
        #if os(Linux)
        setenv("TG_RUST_UI_PAGES", "0", 0)
        #else
        if getenv("TG_RUST_UI_PAGES") == nil { _ = _putenv_s("TG_RUST_UI_PAGES", "0") }
        #endif
    }
}
#endif
