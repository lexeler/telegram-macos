import Foundation

public enum CallWindowGeometry {
    public static func same(_ lhs: CGSize, _ rhs: CGSize) -> Bool { lhs.width == rhs.width && lhs.height == rhs.height }
    public static func fits(_ size: CGSize) -> Bool { size.width <= 200 && size.height <= 120 }

    public static func centred(_ size: CGSize, in visible: CGRect, floor: (CGFloat) -> CGFloat) -> CGRect {
        CGRect(origin: CGPoint(x: floor(visible.origin.x + (visible.size.width - size.width) / 2), y: floor(visible.origin.y + (visible.size.height - size.height) / 2)), size: size)
    }

    public static func local(_ rect: CGRect, in screen: CGRect) -> [Double] {
        [Double(rect.origin.x - screen.origin.x), Double(screen.origin.y + screen.size.height - rect.origin.y - rect.size.height), Double(rect.size.width), Double(rect.size.height)]
    }
}
