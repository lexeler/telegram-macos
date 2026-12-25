import Foundation

public struct CallVideoPlacement: Equatable {
    public let frame: CGRect
    public let rotation: CGFloat
    public let scaleX: CGFloat

    public init(area: CGRect, turns: Int, isMirrored: Bool) {
        frame = turns % 2 == 0 ? area : CGRect(x: area.midX - area.height / 2, y: area.midY - area.width / 2, width: area.height, height: area.width)
        rotation = .pi / 2 * CGFloat(turns)
        scaleX = isMirrored ? -1 : 1
    }
}

public enum CallVideoBackdropLayout {
    public static func area(in bounds: CGSize, display: CGSize, fills: Bool) -> CGRect? {
        guard display.width > 0, display.height > 0, bounds.width > 0, bounds.height > 0, !fills else { return nil }
        let fit = min(bounds.width / max(1, display.width), bounds.height / max(1, display.height))
        let fitted = CGSize(width: (display.width * fit).rounded(.down), height: (display.height * fit).rounded(.down))
        guard !covers(bounds, fitted: fitted) else { return nil }
        let fill = max(bounds.width / display.width, bounds.height / display.height)
        let size = CGSize(width: display.width * fill, height: display.height * fill)
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }

    public static func covers(_ bounds: CGSize, fitted: CGSize) -> Bool {
        bounds.width > 0 && bounds.height > 0 && bounds.width - fitted.width < 1 && bounds.height - fitted.height < 1
    }
}
