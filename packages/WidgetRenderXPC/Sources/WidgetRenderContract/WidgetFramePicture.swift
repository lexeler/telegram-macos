import Foundation
import PlatformServices

/// A frame with its pixels, for systems whose helpers share no surface with the app: the bytes travel in the message.
public struct WidgetFramePicture {
    public static let maximumBytes = 32 << 20

    public let number: Int
    public let slot: Int
    public let width: Double
    public let height: Double
    public let top: Double
    public let sizes: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    /// Premultiplied BGRA, row after row without gaps.
    public let pixels: Data

    public init?(number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int, pixelWidth: Int, pixelHeight: Int, pixels: Data) {
        guard WidgetRenderLimits.accepts(slot: slot), pixels.count <= Self.maximumBytes, pixelWidth > 0, pixelWidth <= WidgetSurfaceLayout.maximumAxis,
              WidgetSurfaceLayout.acceptable(width: pixelWidth, height: pixelHeight, stride: pixelWidth * 4, allocation: pixels.count),
              pixels.count == pixelWidth * 4 * pixelHeight else { return nil }
        (self.number, self.slot, self.width, self.height, self.top, self.sizes) = (number, slot, width, height, top, sizes)
        (self.pixelWidth, self.pixelHeight, self.pixels) = (pixelWidth, pixelHeight, pixels)
    }

    public init?(_ body: Data) {
        guard let parts = IsolatedInlineBulk(IsolatedMessage(body)), parts.count <= Self.maximumBytes, let pixels = parts.copyBytes(),
              let found = IsolatedReader.read(parts.head, { reader in
                  WidgetFramePicture(number: Int(try reader.integer(Int64.self)), slot: Int(try reader.integer(Int32.self)), width: Double(bitPattern: try reader.integer()),
                                     height: Double(bitPattern: try reader.integer()), top: Double(bitPattern: try reader.integer()), sizes: Int(try reader.integer(Int64.self)),
                                     pixelWidth: Int(try reader.integer(Int32.self)), pixelHeight: Int(try reader.integer(Int32.self)), pixels: pixels)
              }), let picture = found else { return nil }
        self = picture
    }

    public var encoded: Data {
        var head = IsolatedWriter()
        head.put(Int64(number))
        head.put(Int32(slot))
        for value in [width, height, top] { head.put(value) }
        head.put(Int64(sizes))
        for value in [pixelWidth, pixelHeight] { head.put(Int32(value)) }
        return IsolatedInlineBulk.message(head: head.data, bulk: pixels).data
    }

    public var surface: PlatformFrameSurface { WidgetPictureSurface(self) }
}

/// The app's own copy of a frame, which no helper can change.
private final class WidgetPictureSurface: PlatformFrameSurface {
    let width: Int
    let height: Int
    let bytesPerElement = 4
    let planeCount = 0
    let pixelFormat = WidgetSurfaceLayout.bgraPixelFormat
    let isInUse = false
    private let pixels: Data
    var bytesPerRow: Int { width * bytesPerElement }
    var allocationSize: Int { pixels.count }

    init(_ picture: WidgetFramePicture) { (width, height, pixels) = (picture.pixelWidth, picture.pixelHeight, picture.pixels) }

    func copyBytes(offset: Int, count: Int) -> Data? {
        guard offset >= 0, count >= 0, count <= pixels.count - offset else { return nil }
        let start = pixels.startIndex + offset
        return pixels.subdata(in: start ..< start + count)
    }

    func readOnlyBytes(count: Int) -> Data? { copyBytes(offset: 0, count: count) }
    func zeroBytes(offset _: Int, count _: Int) -> Bool { false }
    func writeBytes(_: Data, range _: Range<Int>, at _: Int) -> Bool { false }
    func writeRows(_: Data, from _: Int, sourceRow _: Int, rowBytes _: Int, rows _: Int, at _: Int, targetRow _: Int) -> Bool { false }
    func planes<Plane>(_: (_ width: Int, _ height: Int, _ bytesPerRow: Int, _ bytesPerElement: Int, _ offset: Int) -> Plane) -> [Plane]? { nil }
    func removeAllAttachments() {}
    func tagSRGB() {}
}
