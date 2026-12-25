#if !canImport(AppKit) && !canImport(UIKit)
import Foundation
import PlatformServices
import WidgetRenderContract
import WidgetSandbox

public final class PortableRemoteWidgetHost: WidgetSandbox.PlatformView, PlatformRemoteWidgetHost {
    public struct Shown {
        public let surface: PlatformFrameSurface
        public let frame: CGRect
        public let scale: CGFloat
    }

    private final class Surface: PlatformSurface {
        var frame: CGRect { .zero }
        var isShown: Bool { true }
        var shownOpacity: Float { 1 }
        var fillAlpha: CGFloat { 0 }
        var hasContents: Bool { false }
        var isMoving: Bool { false }
        var parentSurface: PlatformSurface? { nil }
        var childSurfaces: [PlatformSurface] { [] }
    }

    public weak var owner: PlatformRemoteWidgetOwner?
    public let surfaces: PlatformSurface = Surface()
    public var isHidden = false
    public var alphaValue: CGFloat = 1
    public var window: PlatformWindow? { didSet { for observer in windowObservers.values { observer(window) } } }
    public var visibleRect: CGRect? { didSet { if visibleRect != oldValue { owner?.viewportChanged() } } }
    public var onShown: ((Shown?) -> Void)?
    public private(set) var shown: Shown?
    public var mount: AnyObject?

    private var layoutObservers: [Int: () -> Void] = [:]
    private var windowObservers: [Int: (PlatformWindow?) -> Void] = [:]
    private var observerCount = 0

    public convenience init(width: CGFloat) {
        self.init(frame: CGRect(x: 0, y: 0, width: width, height: 300))
    }

    public override var frame: CGRect {
        didSet {
            guard frame != oldValue else { return }
            if frame.size != oldValue.size {
                owner?.geometryChanged()
                for observer in layoutObservers.values { observer() }
            }
            if frame.origin != oldValue.origin { owner?.viewportChanged() }
        }
    }

    public override func onScreenChanged() {
        owner?.visibilityChanged()
        owner?.viewportChanged()
    }

    public var windowVisible: Bool { isOnScreen && !isHidden }

    public var viewport: (top: Double, height: Double)? {
        guard isOnScreen, let owner, Double(bounds.height) > owner.windowThreshold else { return nil }
        let area = visibleRect.map { $0.intersection(bounds) } ?? bounds
        guard !area.isNull, area.height > 0 else { return nil }
        return (Double(area.minY), Double(area.height))
    }

    public func show(_ surface: PlatformFrameSurface, frame: CGRect, scale: CGFloat) {
        shown = Shown(surface: surface, frame: frame, scale: scale)
        onShown?(shown)
    }

    public func clearContent() {
        shown = nil
        onShown?(nil)
    }

    public func deliver(_ input: PlatformRemoteWidgetInput) { owner?.input(input) }
    public func scrolls(at point: CGPoint) -> Bool { owner?.scrolls(at: point) ?? false }
    public func menuClick(at point: CGPoint, pass: @escaping () -> Void) {
        guard let owner else { return pass() }
        owner.menuClick(at: point, pass: pass)
    }

    public var exposedBounds: CGRect {
        guard isOnScreen else { return .zero }
        return visibleRect.map { $0.intersection(bounds) } ?? bounds
    }

    public var isConcealed: Bool { !isOnScreen || isHidden }
    public var isFlipped: Bool { true }
    public var hostWindow: PlatformWindow? { window }
    public var parentHost: PlatformHost? { superview as? PlatformHost }
    public var subhosts: [PlatformHost] { subviews.compactMap { $0 as? PlatformHost } }

    public func isWithin(_ ancestor: PlatformHost) -> Bool {
        var view: WidgetSandbox.PlatformView? = self
        while let current = view {
            if current === ancestor { return true }
            view = current.superview
        }
        return false
    }

    private func origin(in root: PlatformHost?) -> CGPoint {
        var place = CGPoint.zero, view: WidgetSandbox.PlatformView? = self
        while let current = view, current !== root {
            place = CGPoint(x: place.x + current.frame.minX, y: place.y + current.frame.minY)
            view = current.superview
        }
        return place
    }

    private func offset(_ host: PlatformHost?) -> CGPoint { (host as? PortableRemoteWidgetHost)?.origin(in: nil) ?? .zero }

    public func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint {
        let mine = origin(in: nil), theirs = offset(target)
        return CGPoint(x: point.x + mine.x - theirs.x, y: point.y + mine.y - theirs.y)
    }

    public func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint {
        let mine = origin(in: nil), theirs = offset(source)
        return CGPoint(x: point.x - mine.x + theirs.x, y: point.y - mine.y + theirs.y)
    }

    public func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { CGRect(origin: point(rect.origin, toHost: target), size: rect.size) }
    public func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { CGRect(origin: point(rect.origin, fromHost: source), size: rect.size) }

    public func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {
        (slot as? WidgetSandbox.PlatformView).map(addSubview)
    }

    public func deliver(_ event: PlatformInputEvent) {}

    public func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation {
        observerCount += 1
        let id = observerCount
        layoutObservers[id] = changed
        return PlatformBlockObservation { [weak self] in self?.layoutObservers[id] = nil }
    }

    public func observeHostWindow(_ changed: @escaping (PlatformWindow?) -> Void) -> PlatformObservation {
        observerCount += 1
        let id = observerCount
        windowObservers[id] = changed
        return PlatformBlockObservation { [weak self] in self?.windowObservers[id] = nil }
    }
}

public enum PortableRemoteWidgets {
    public static func install() {
        Platform.remoteWidgetHost = { PortableRemoteWidgetHost(width: $0) }
        RemoteWidgetRenderer.channels = WidgetServiceHelper.channels { Platform.current.isolatedService(WidgetServiceHelper.helper) }
    }
}
#endif
