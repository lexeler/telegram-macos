import Foundation
import PlatformServices

public extension PlatformHost {
    /// Whether the window of this view counts from its upper edge. A Mac window counts from the lower one, also when its content view is flipped.
    var windowCountsFromTop: Bool {
        (point(CGPoint(x: 0, y: 1), toHost: nil).y > point(.zero, toHost: nil).y) == isFlipped
    }

    /// A rectangle given in the coordinates of the window that this view fills, counted from the upper edge.
    func topDown(windowRect rect: CGRect) -> CGRect {
        windowCountsFromTop ? rect : CGRect(x: rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}
