import Foundation
import LoomUI

package extension LoomView {
    func windowOrigin(_ origin: CGPoint, draggedBy distance: CGPoint) -> CGPoint {
        let start = convert(CGPoint.zero, to: nil), end = convert(distance, to: nil)
        return CGPoint(x: origin.x + end.x - start.x, y: origin.y + end.y - start.y)
    }
}
