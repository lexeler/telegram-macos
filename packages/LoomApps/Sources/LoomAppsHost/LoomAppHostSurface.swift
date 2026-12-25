import Foundation
import LoomAppsCore
import LoomUI

protocol LoomAppHostSurface: AnyObject {
    var contentBoundsSize: CGSize? { get }
    var isContained: Bool { get }
    func attach(_ host: LoomAppHost)
    func openWindow(title: String, size: CGSize, minSize: CGSize, dark: Bool)
    func setApplicationIcon(_ data: Data, expectedWidth: Int, expectedHeight: Int)
    func applyAppearance(dark: Bool)
    func show(_ view: LoomView)
    func showNotice(_ view: LoomView)
    func terminate()
    /// The surface draws the app itself and sends the pictures to Telegram, which shows them in its own window.
    var drawsPictures: Bool { get }
    func windowChanged(_ spec: LoomAppWindowSpec)
    func input(_ input: LoomAppInput)
}

extension LoomAppHostSurface {
    var drawsPictures: Bool { false }
    func windowChanged(_ spec: LoomAppWindowSpec) {}
    func input(_ input: LoomAppInput) {}
}
