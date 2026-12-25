import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import WidgetRenderXPC
import WidgetSandbox

enum HTMLWidgetSystem {
    static var runsWidgets: Bool {
        #if canImport(WebKit) && !LOOM_PORTABLE
        true
        #else
        false
        #endif
    }

    static var webKitPool: (ready: Int, reused: Int) {
        #if canImport(WebKit) && !LOOM_PORTABLE
        (RendererPool.shared.count, RendererPool.shared.recycled)
        #else
        (0, 0)
        #endif
    }

    static func prepareWebKitPool(width: CGFloat, theme: String) {
        #if canImport(WebKit) && !LOOM_PORTABLE
        RendererPool.shared.width = width
        RendererPool.shared.theme = theme
        RendererPool.shared.targetSize = 2
        #endif
    }

    static func guest(_ screen: LoomEmbeddedScreen?, frame: CGRect) -> WidgetSandbox.PlatformView {
        #if canImport(WebKit) && !LOOM_PORTABLE
        screen?.view ?? LoomHostView(frame: frame)
        #else
        WidgetSandbox.PlatformView(frame: frame)
        #endif
    }

    static func mounted(_ guest: WidgetSandbox.PlatformView?) -> LoomHost? {
        #if canImport(WebKit) && !LOOM_PORTABLE
        guest as AnyObject? as? LoomHost
        #elseif !canImport(AppKit) && !canImport(UIKit)
        (guest as? PortableRemoteWidgetHost).map(WidgetFrameMount.mount(of:))
        #else
        nil
        #endif
    }

    static func fit(_ view: LoomView, to viewport: CGSize) {
        #if canImport(WebKit) && !LOOM_PORTABLE
        view.setBoundsSize(viewport)
        #endif
    }

    static func show(_ snapshot: HTMLTwidgetSnapshot?, in slot: HTMLSnapshotLayer) {
        #if canImport(WebKit) && !LOOM_PORTABLE
        if let snapshot { snapshot.install(in: slot.layer) } else { slot.layer.sublayers = nil }
        #else
        guard let snapshot, let pixels = snapshot.image.pixels else {
            slot.layer.contents = nil
            return
        }
        var bytes = [UInt8](pixels.premultipliedRGBA)
        for index in stride(from: 0, to: bytes.count - 3, by: 4) { bytes.swapAt(index, index + 2) }
        slot.layer.contentsGravity = .resize
        slot.layer.contents = LoomPixelImage(width: snapshot.image.width, height: snapshot.image.height, bytesPerRow: snapshot.image.width * 4, pixels: bytes)
        #endif
    }

    static func wheelTarget(in guest: LoomHost?, at point: CGPoint) -> AnyObject? {
        #if canImport(WebKit) && !LOOM_PORTABLE
        guard let host = guest?.appKitView, let parent = host.superview else { return nil }
        return host.hitTest(parent.point(point, fromHost: nil))
        #else
        nil
        #endif
    }
}
