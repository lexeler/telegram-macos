import Foundation
import LoomAppsCore
import LoomCore
import LoomUI

/// The picture source that needs nothing but the portable Loom: it draws the laid out elements of the view as boxes (interactive ones filled)
/// on the theme's background. It is what the helper uses until the software painter of LoomDesktop can be reached without a window.
final class LayoutPictureSource: LoomAppPictureSource {
    private var size = CGSize(width: LoomAppManifest.defaultWidth, height: LoomAppManifest.defaultHeight)
    private weak var view: LoomView?
    private var pressed: CGPoint?

    func open(size: CGSize) { self.size = size }

    func attach(_ view: LoomView) {
        self.view = view
        view.frame = CGRect(origin: .zero, size: size)
    }

    func resize(to size: CGSize) {
        self.size = size
        view?.frame = CGRect(origin: .zero, size: size)
    }

    func deliver(_ input: LoomAppInput) {
        guard let view else { return }
        let point = CGPoint(x: input.x, y: input.y)
        switch input.kind {
        case .down where input.button == 0:
            pressed = point
        case .up where input.button == 0:
            defer { pressed = nil }
            if let pressed, hypot(pressed.x - point.x, pressed.y - point.y) <= 6 { _ = view.click(at: point) }
        default:
            break
        }
    }

    func picture(scale: Int) -> LoomAppRendered? {
        guard let view, scale >= 1 else { return nil }
        for _ in 0..<3 {
            _ = view.runtime.flush()
            view.updateNow()
        }
        let width = Int(size.width) * scale, height = Int(size.height) * scale
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        func bytes(_ color: LoomColor) -> [UInt8] {
            let c = (color.components ?? [1, 1, 1, 1]).map { Double($0) }
            let alpha = c.count > 3 ? c[3] : 1
            return [c[2], c[1], c[0]].map { UInt8(max(0, min(255, $0 * alpha * 255))) } + [UInt8(max(0, min(255, alpha * 255)))]
        }
        func fill(_ rect: CGRect, _ color: [UInt8]) {
            let x0 = max(0, Int((rect.minX * CGFloat(scale)).rounded())), x1 = min(width, Int((rect.maxX * CGFloat(scale)).rounded()))
            let y0 = max(0, Int((rect.minY * CGFloat(scale)).rounded())), y1 = min(height, Int((rect.maxY * CGFloat(scale)).rounded()))
            guard x1 > x0, y1 > y0 else { return }
            for y in y0..<y1 { for x in x0..<x1 { pixels.replaceSubrange((y * width + x) * 4..<(y * width + x) * 4 + 4, with: color) } }
        }
        let background = bytes(view.theme.color(nil, default: "background"))
        fill(CGRect(origin: .zero, size: size), [background[0], background[1], background[2], 255])
        let ink = bytes(view.theme.color(nil, default: "text"))
        let outline = ink.map { UInt8(Int($0) / 3) }
        for element in view.elements(where: { _ in true }, limit: 400) where element !== view.runtime.root {
            let frame = view.rect(of: element).intersection(CGRect(origin: .zero, size: size))
            guard !frame.isNull, frame.width >= 1, frame.height >= 1 else { continue }
            if element.isInteractive { fill(frame.insetBy(dx: 1, dy: 1), [0x80, 0x60, 0x20, 0xff].map { UInt8(Int($0) * Int(background[3]) / 255) }) }
            let line = 1 / CGFloat(scale)
            fill(CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: line), outline)
            fill(CGRect(x: frame.minX, y: frame.maxY - line, width: frame.width, height: line), outline)
            fill(CGRect(x: frame.minX, y: frame.minY, width: line, height: frame.height), outline)
            fill(CGRect(x: frame.maxX - line, y: frame.minY, width: line, height: frame.height), outline)
        }
        return LoomAppRendered(width: width, height: height, pixels: Data(pixels))
    }
}
