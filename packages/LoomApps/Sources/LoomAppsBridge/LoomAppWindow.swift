import Foundation
import LoomAppsCore

/// What Telegram asks for when an app wants a window of its own and draws it in its own process: the title and the limits are the manifest's,
/// as on Windows and the Mac.
public struct LoomAppWindowRequest: Equatable {
    public let title: String
    public let width: Int
    public let height: Int
    public let minimumWidth: Int
    public let minimumHeight: Int
    public let dark: Bool

    public init(manifest: LoomAppManifest, dark: Bool) {
        title = manifest.title
        width = manifest.width
        height = manifest.height
        minimumWidth = LoomAppManifest.widths.lowerBound
        minimumHeight = LoomAppManifest.heights.lowerBound
        self.dark = dark
    }
}

/// The window that shows the finished pictures of an app and gives back what the user does in it. Everything the app sends has been
/// checked by the session before `show`; everything that comes from the user is checked again by the helper.
public protocol LoomAppWindowPresenter: AnyObject {
    /// Pixels per point of the window now: 1 or 2.
    var scale: Int { get }
    var onInput: ((LoomAppInput) -> Void)? { get set }
    /// The window's content size in points and its scale, after the user resized it or moved it to another screen.
    var onResize: ((_ width: Int, _ height: Int, _ scale: Int) -> Void)? { get set }
    /// The user closed the window.
    var onClose: (() -> Void)? { get set }
    func show(_ picture: LoomAppPicture)
    func setDark(_ dark: Bool)
    func close()
}
