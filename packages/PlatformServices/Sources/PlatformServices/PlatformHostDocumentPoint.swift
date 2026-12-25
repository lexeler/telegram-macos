import Foundation

public extension PlatformHost {
    /// A point of the window in the space Loom's documents use: counted from the top on every system. The Mac's content view is not flipped, so its window points count from the bottom
    /// and are turned here; a flipped host (Linux, Windows, a flipped Mac view) already counts from the top. Whoever needs a pointer or a place in document space asks here and
    /// does not turn `y` itself.
    func documentPoint(fromWindow point: CGPoint) -> CGPoint {
        let local = self.point(point, fromHost: nil)
        return isFlipped ? local : CGPoint(x: local.x, y: bounds.height - local.y)
    }
}
