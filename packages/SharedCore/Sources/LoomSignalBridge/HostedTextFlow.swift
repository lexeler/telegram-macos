import Foundation
import LoomUI
import PlatformServices

@available(macOS 12, *)
public protocol TextFlowLayout: AnyObject {
    var text: NSMutableAttributedString { get }
    var onEdit: (() -> Void)? { get set }
    var width: CGFloat { get set }
    var height: CGFloat { get }
    func invalidate()
    func hide(_ ranges: [NSRange], insteadOf shown: [NSRange])
    func segments(in range: NSRange) -> [CGRect]
    func visitLines(_ visit: (PlatformTextFlowLine) -> Bool)
    func paint(at origin: CGPoint) -> LoomContextPaint
}

@available(macOS 12, *)
public final class HostedTextFlow: PlatformTextFlow {
    private let layout: TextFlowLayout
    private var hidden: [NSRange] = []

    public init(_ layout: TextFlowLayout) { self.layout = layout }

    public var text: NSMutableAttributedString { layout.text }
    public var height: CGFloat { layout.height }

    public var onEdit: (() -> Void)? {
        get { layout.onEdit }
        set { layout.onEdit = newValue }
    }

    public var width: CGFloat {
        get { layout.width }
        set { layout.width = newValue }
    }

    public func invalidate() { layout.invalidate() }

    public func hide(_ ranges: [NSRange]) {
        let whole = NSRange(location: 0, length: text.length), ranges = ranges.filter(holds)
        layout.hide(ranges, insteadOf: hidden.map { NSIntersectionRange($0, whole) }.filter { $0.length > 0 })
        hidden = ranges
    }

    public func segments(in range: NSRange) -> [CGRect] { holds(range) ? layout.segments(in: range) : [] }
    public func visitLines(_ visit: (PlatformTextFlowLine) -> Bool) { layout.visitLines(visit) }
    public func paint(at origin: CGPoint) -> Any { layout.paint(at: origin) }

    private func holds(_ range: NSRange) -> Bool { range.location >= 0 && range.length >= 0 && range.location <= text.length && range.length <= text.length - range.location }
}
