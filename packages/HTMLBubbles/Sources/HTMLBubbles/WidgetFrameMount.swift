#if !canImport(AppKit) && !canImport(UIKit)
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import WidgetRenderXPC
import WidgetSandbox

final class WidgetFrameMount: LoomPlatformView {
    private weak var host: PortableRemoteWidgetHost?
    private let picture = SimpleLayer()

    static func mount(of host: PortableRemoteWidgetHost) -> WidgetFrameMount {
        if let known = host.mount as? WidgetFrameMount { return known }
        let mount = WidgetFrameMount(frame: CGRect(origin: .zero, size: host.frame.size))
        mount.host = host
        host.mount = mount
        host.onShown = { [weak mount] shown in mount?.show(shown) }
        mount.show(host.shown)
        return mount
    }

    required init(frame: CGRect) {
        super.init(frame: frame)
        picture.contentsGravity = .resize
        layer?.addSublayer(picture)
    }

    private func show(_ shown: PortableRemoteWidgetHost.Shown?) {
        guard let shown, let bytes = shown.surface.copyBytes(offset: 0, count: shown.surface.allocationSize),
              let image = LoomPixelImage(width: shown.surface.width, height: shown.surface.height, bytesPerRow: shown.surface.bytesPerRow, pixels: [UInt8](bytes)) else {
            picture.contents = nil
            return
        }
        picture.contentsScale = shown.scale
        picture.frame = shown.frame
        picture.contents = image
    }

    override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        tellHost()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tellHost()
    }

    override func viewDidHide() {
        super.viewDidHide()
        tellHost()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        tellHost()
    }

    override func layout() {
        super.layout()
        tellHost()
    }

    private func tellHost() {
        guard let host else { return }
        let size = bounds.size
        if host.frame.size != size { host.frame = CGRect(origin: host.frame.origin, size: size) }
        host.window = window as? PlatformWindow
        let isShown = window?.isVisible == true && !isHiddenOrHasHiddenAncestor && !exposedBounds.isEmpty
        if host.isOnScreen != isShown { host.isOnScreen = isShown }
        host.visibleRect = isShown ? exposedBounds : nil
    }

    override func deliver(_ event: LoomInputEvent) {
        guard let host, let kind = Self.kind(of: event.eventKind) else { return super.deliver(event) }
        let point = convert(event.locationInWindow, from: nil)
        if kind == .scroll {
            guard host.scrolls(at: point) else { return super.deliver(event) }
            host.deliver(PlatformRemoteWidgetInput(kind: .scroll, x: Double(point.x), y: Double(point.y), deltaX: Double(event.scrollingDeltaX), deltaY: Double(event.scrollingDeltaY),
                                                   precise: event.hasPreciseScrollingDeltas))
        } else {
            host.deliver(PlatformRemoteWidgetInput(kind: kind, x: Double(point.x), y: Double(point.y), clickCount: max(event.clickCount, 1)))
        }
    }

    private static func kind(of event: LoomEventKind) -> PlatformRemoteWidgetInput.Kind? {
        switch event {
        case .primaryDown: return .down
        case .primaryDragged: return .drag
        case .primaryUp: return .up
        case .moved, .entered: return .move
        case .exited: return .exit
        case .scroll: return .scroll
        default: return nil
        }
    }
}
#endif
