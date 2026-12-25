import Foundation
import LoomCore
import LoomUI
import MediaDecodeXPC
import PlatformServices

public final class PortableFilmLayer: SimpleLayer, PlatformVideoSurface {
    private let lock = NSLock()
    private var waiting: LoomPixelImage??
    private var isSeen = true
    private var isLooking = false

    public override init() {
        super.init()
        contentsGravity = LoomLayerGravity(PlatformMediaPlaybackRules.gravity(fill: true))
        masksToBounds = true
    }

    public static func install(decoder: PlatformMediaDecoding = MediaDecodeEditingSource()) {
        PortableMediaPlayers.install(PortableMediaPlayers(decoder: decoder, makeSurface: { PortableFilmLayer() }))
    }

    public func show(_ frame: PlatformVideoFrame) { prepared(frame)() }

    public func prepared(_ frame: PlatformVideoFrame) -> () -> Void {
        let picture = Self.picture(frame)
        return { self.present(picture) }
    }

    private static func picture(_ frame: PlatformVideoFrame) -> LoomPixelImage? {
        let turns = Int(frame.look.turn.rawValue), processors = ProcessInfo.processInfo.activeProcessorCount, original = frame.original as? MediaPlaneBuffer
        if let upright = original?.turned(quarters: turns) {
            return LoomPixelImage(width: upright.width, height: upright.height, bytesPerRow: upright.width * 4, pixels: upright.bgra(processors: processors))
        }
        return PortableSampleVideoLayer.image(original?.bgra(processors: processors) ?? frame.bgra, width: frame.width, height: frame.height, turns: turns)
    }

    public func clear() { present(nil) }
    public func setAspectFill(_ fill: Bool) { contentsGravity = LoomLayerGravity(PlatformMediaPlaybackRules.gravity(fill: fill)) }

    public var isShown: Bool {
        if Thread.isMainThread { return look() }
        let (isSeen, isFirst) = lock.withLock { () -> (Bool, Bool) in
            defer { isLooking = isLooking || !self.isSeen }
            return (self.isSeen, !self.isSeen && !isLooking)
        }
        if isFirst { DispatchQueue.main.async { [weak self] in _ = self?.look() } }
        return isSeen
    }

    public override func hierarchyDidChange() {
        super.hierarchyDidChange()
        _ = look()
    }

    private func present(_ picture: LoomPixelImage?) {
        let isFirst = lock.withLock {
            defer { waiting = .some(picture) }
            return waiting == nil
        }
        guard isFirst else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let next = self.lock.withLock({ () -> LoomPixelImage?? in
                defer { self.waiting = nil }
                return self.waiting
            }) else { return }
            self.contents = next
            _ = self.look()
        }
    }

    private func look() -> Bool {
        let isSeen = isOnScreen
        lock.withLock { (self.isSeen, isLooking) = (isSeen, false) }
        return isSeen
    }

    private var isOnScreen: Bool {
        let layers = Array(sequence(first: self as SimpleLayer, next: \.superlayer))
        guard isInHierarchy, let view = hostView, let root = layers.last, !layers.contains(where: \.isHidden) else { return false }
        guard let window = view.window else { return true }
        guard window.isVisible, window.isOccluded != true else { return false }
        let start: CGPoint = view is LoomLayerView ? root.frame.origin : .zero, one = convert(CGPoint.zero, to: root), other = convert(CGPoint(x: bounds.width, y: bounds.height), to: root)
        let frame = CGRect(x: start.x + min(one.x, other.x), y: start.y + min(one.y, other.y), width: bounds.width, height: bounds.height)
        return !frame.isEmpty && !frame.intersection(view.visibleRect).isEmpty
    }
}
