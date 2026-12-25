import Foundation

/// Where an upright picture of a call goes so that it shows turned and mirrored as the frame asks: the layer gets `frame`, then the rotation, then the mirror.
/// One rule for the picture and for the backdrop behind it, the same on every system.
public struct CallVideoPlacement: Equatable {
    public let frame: CGRect
    public let rotation: CGFloat
    public let scaleX: CGFloat

    /// `area` is where the turned picture shows. A quarter turn needs a layer with the sides swapped, round the same centre.
    public init(area: CGRect, turns: Int, isMirrored: Bool) {
        frame = turns % 2 == 0 ? area : CGRect(x: area.midX - area.height / 2, y: area.midY - area.width / 2, width: area.height, height: area.width)
        rotation = .pi / 2 * CGFloat(turns)
        scaleX = isMirrored ? -1 : 1
    }
}

public enum CallVideoBackdropLayout {
    /// Where the backdrop shows: the picture's aspect, filling `bounds`. Nil when it would stay invisible, because the picture covers the view anyway.
    public static func area(in bounds: CGSize, display: CGSize, fills: Bool) -> CGRect? {
        guard display.width > 0, display.height > 0, bounds.width > 0, bounds.height > 0, !fills else { return nil }
        let fit = min(bounds.width / max(1, display.width), bounds.height / max(1, display.height))
        let fitted = CGSize(width: (display.width * fit).rounded(.down), height: (display.height * fit).rounded(.down))
        guard !covers(bounds, fitted: fitted) else { return nil }
        let fill = max(bounds.width / display.width, bounds.height / display.height)
        let size = CGSize(width: display.width * fill, height: display.height * fill)
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// The picture reaches the edges of the view, within half a point.
    public static func covers(_ bounds: CGSize, fitted: CGSize) -> Bool {
        bounds.width > 0 && bounds.height > 0 && bounds.width - fitted.width < 1 && bounds.height - fitted.height < 1
    }
}
