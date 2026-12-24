import Foundation
#if !os(macOS)
import BoundedInflate
import Svg
#endif

public final class ChatBackgroundPattern: Hashable {
    public static let usualSize = CGSize(width: 400, height: 800)
    static let maximumBytes = 8 << 20
    static let maximumSide: CGFloat = 4096

    public let size: CGSize
    let width: Int
    let height: Int
    let coverage: [UInt8]

    public init?(coverage: [UInt8], width: Int, height: Int, size: CGSize) {
        guard (1 ... Int(Self.maximumSide)).contains(width), (1 ... Int(Self.maximumSide)).contains(height), coverage.count == width * height,
              size.width > 0, size.height > 0, size.width <= Self.maximumSide, size.height <= Self.maximumSide else { return nil }
        (self.coverage, self.width, self.height, self.size) = (coverage, width, height, size)
    }

    #if !os(macOS)
    public static func unpacked(_ file: Data) -> Data? {
        guard !file.isEmpty, file.count <= maximumBytes else { return nil }
        guard file.starts(with: [0x1f, 0x8b]) else { return file }
        return BoundedInflate.decompress(file, format: .gzip, maximumOutputSize: maximumBytes)
    }

    public convenience init?(svg file: Data, size: CGSize = usualSize, scale: CGFloat = 1) {
        guard scale >= 1, (1 ... Self.maximumSide).contains(size.width * scale), (1 ... Self.maximumSide).contains(size.height * scale),
              let svg = Self.unpacked(file), let image = createSvgImageNanoAtScale(svg, size, nil, scale) else { return nil }
        var coverage = [UInt8]()
        coverage.reserveCapacity(image.width * image.height)
        for row in 0 ..< image.height {
            for column in 0 ..< image.width { coverage.append(image.pixels[row * image.bytesPerRow + column * 4 + 3]) }
        }
        self.init(coverage: coverage, width: image.width, height: image.height, size: size)
    }
    #endif

    public static func == (lhs: ChatBackgroundPattern, rhs: ChatBackgroundPattern) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
