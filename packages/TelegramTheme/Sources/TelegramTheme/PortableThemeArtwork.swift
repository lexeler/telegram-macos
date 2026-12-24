#if !canImport(CoreGraphics)
import Foundation
import LoomCore
import LoomUI
import PlatformServices

func renderThemeArtwork(_ size: CGSize, _ layers: [ThemeArtworkLayer], rotated: Bool = false, scale: CGFloat = System.backingScale) -> LoomPixelImage {
    var canvas = ThemeArtworkCanvas(size: size, scale: scale, rotated: rotated)
    layers.forEach { canvas.draw($0) }
    return canvas.image
}

private extension LoomPictureDrawing {
    mutating func stencil(_ image: LoomPixelImage, in rect: CGRect) {
        clip(to: rect, mask: image)
        fill(rect, .black)
    }
}

private struct ThemeArtworkCanvas {
    enum Blend { case normal, copy, difference, erase }

    private struct Paint {
        let bytes: [UInt8]
        let bytesPerRow: Int
        let bytesPerPixel: Int
    }

    private struct Tap {
        let first: Int
        let second: Int
        let weight: UInt16
    }

    private static let sixteenths: [UInt16] = [0, 1, 2, 4, 8, 12, 14, 15, 16]

    private let size: CGSize
    private let scale: CGFloat
    private let rotated: Bool
    private let width: Int
    private let height: Int
    private let fillsWholePixels: Bool
    private var pixels: [UInt8]
    private var coverage: [UInt8]?
    private var isFlipped = false
    private var blend = Blend.normal

    init(size: CGSize, scale: CGFloat, rotated: Bool) {
        let blank = LoomPictureDrawing(size: size, scale: scale)
        (self.size, self.scale, self.rotated, width, height) = (size, blank.scale, rotated, blank.pixelWidth, blank.pixelHeight)
        fillsWholePixels = size.width * blank.scale == CGFloat(blank.pixelWidth) && size.height * blank.scale == CGFloat(blank.pixelHeight)
            && LoomRuntimeLimits.bitmap(width: CGFloat(blank.pixelWidth), height: CGFloat(blank.pixelHeight), scale: 1) != nil
        pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    private var bounds: CGRect { CGRect(origin: .zero, size: size) }
    var image: LoomPixelImage { LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels)! }

    mutating func draw(_ layer: ThemeArtworkLayer) {
        switch layer {
        case let .shape(svg, color, copy):
            guard let mask = shapeMask(svg) else { return }
            composite(paint(color.cgColor), copy ? .copy : .normal, mask: mask)
        case let .clip(svg):
            if let mask = shapeMask(svg) { clip(mask) }
        case let .mask(image):
            if rotated { isFlipped.toggle() }
            clip(stretchedAlpha(of: image) ?? alpha(of: picture { $0.stencil(image, in: $0.bounds) }))
        case .difference:
            blend = .difference
        case let .fill(color):
            composite(paint(color), blend)
        case .clear:
            composite(paint(.black), .erase)
        case let .stroke(color, lineWidth, inset):
            let outer = alpha(of: picture { $0.fillEllipse(bounds.insetBy(dx: inset - lineWidth / 2, dy: inset - lineWidth / 2), .black) })
            let inner = alpha(of: picture { $0.fillEllipse(bounds.insetBy(dx: inset + lineWidth / 2, dy: inset + lineWidth / 2), .black) })
            composite(paint(color.cgColor), blend, mask: zip(outer, inner).map { Self.product($0, 255 - $1) })
        case let .gradient(colors, cornerRadius):
            let mask = cornerRadius.flatMap { shapeMask("<rect width=\"\(size.width)\" height=\"\(size.height)\" rx=\"\($0)\"/>") }
            let start = CGPoint(x: 0, y: cornerRadius == nil ? 0 : size.height), end = CGPoint(x: cornerRadius == nil ? 0 : size.width, y: size.height)
            composite(paint(picture(flipped: isFlipped != rotated) { $0.fillGradient(colors.map(\.cgColor), from: start, to: end) }), blend, mask: mask)
        case let .image(source, frame):
            composite(paint(picture(flipped: isFlipped != rotated) { $0.draw(source, in: frame) }), blend)
        case let .imageCutout(source, frame):
            composite(paint(picture(flipped: isFlipped != rotated) { $0.stencil(source, in: frame) }), .erase)
        }
    }

    private func picture(flipped: Bool? = nil, _ draw: (inout LoomPictureDrawing) -> Void) -> LoomPixelImage? {
        var drawing = LoomPictureDrawing(size: size, scale: scale)
        if flipped ?? isFlipped { drawing.mirror(vertically: true) }
        draw(&drawing)
        return drawing.image()
    }

    private func paint(_ image: LoomPixelImage?) -> Paint? {
        guard let image, image.width == width, image.height == height else { return nil }
        return Paint(bytes: image.pixels, bytesPerRow: image.bytesPerRow, bytesPerPixel: 4)
    }

    private func paint(_ color: LoomColor) -> Paint? {
        guard fillsWholePixels else { return paint(picture { $0.fill($0.bounds, color) }) }
        var dot = LoomPictureDrawing(size: CGSize(width: 1, height: 1))
        dot.fill(dot.bounds, color)
        return dot.image().map { Paint(bytes: $0.pixels, bytesPerRow: 0, bytesPerPixel: 0) }
    }

    private func shapeMask(_ svg: String) -> [UInt8]? {
        ThemeShapeMasks.shared.mask(svg, size: size, scale: scale).map { mask in
            stretchedAlpha(of: mask) ?? alpha(of: picture { $0.draw(mask, in: $0.bounds) })
        }
    }

    private func stretchedAlpha(of image: LoomPixelImage) -> [UInt8]? {
        guard fillsWholePixels, image.width <= width, image.height <= height else { return nil }
        var drawing = LoomPictureDrawing(size: size, scale: scale)
        if isFlipped { drawing.mirror(vertically: true) }
        let place = drawing.transform.concatenating(CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 0, ty: CGFloat(height))).inverted()
        let across = CGFloat(image.width) / size.width, down = CGFloat(image.height) / size.height
        let left = (place.a * 0.5 + place.tx) * across, top = (size.height - place.d * 0.5 - place.ty) * down
        let columns = (0 ..< width).map { Self.tap(left + CGFloat($0) * place.a * across, of: image.width) }
        var line = [UInt16](repeating: 0, count: image.width)
        var alpha = [UInt8](repeating: 0, count: width * height)
        for row in 0 ..< height {
            let rows = Self.tap(top - CGFloat(row) * place.d * down, of: image.height)
            let upper = rows.first * image.bytesPerRow + 3, lower = rows.second * image.bytesPerRow + 3
            for column in 0 ..< image.width {
                line[column] = UInt16(image.pixels[upper + column * 4]) &* (16 - rows.weight) &+ UInt16(image.pixels[lower + column * 4]) &* rows.weight
            }
            let start = row * width
            for (column, tap) in columns.enumerated() {
                alpha[start + column] = UInt8(truncatingIfNeeded: (line[tap.first] &* (16 - tap.weight) &+ line[tap.second] &* tap.weight &+ 128) >> 8)
            }
        }
        return alpha
    }

    private static func tap(_ center: CGFloat, of count: Int) -> Tap {
        let center = max(0, min(Double(count), Double(center))), left = (center - 0.5).rounded(.down), low = Int(left)
        let weight = sixteenths[Int((max(0, min(1, center - 0.5 - left)) * 8).rounded())]
        guard weight > 0, low >= 0, low + 1 < count else {
            let only = max(0, min(count - 1, low))
            return Tap(first: only, second: only, weight: 0)
        }
        return Tap(first: low, second: low + 1, weight: weight)
    }

    private func alpha(of image: LoomPixelImage?) -> [UInt8] {
        guard let image, image.width == width, image.height == height else { return [UInt8](repeating: 0, count: width * height) }
        return (0 ..< height).flatMap { row in (0 ..< width).map { image.pixels[row * image.bytesPerRow + $0 * 4 + 3] } }
    }

    private mutating func clip(_ mask: [UInt8]) {
        coverage = coverage.map { zip($0, mask).map(Self.product) } ?? mask
    }

    private mutating func composite(_ paint: Paint?, _ blend: Blend, mask: [UInt8]? = nil) {
        guard let paint else { return }
        let covers = mask.map { mask in coverage.map { zip($0, mask).map(Self.product) } ?? mask } ?? coverage
        var canvas: [UInt8] = []
        swap(&canvas, &pixels)
        defer { swap(&canvas, &pixels) }
        if covers == nil, paint.bytesPerPixel == 0, paint.bytes[3] == 255, blend == .normal || blend == .copy {
            let (first, second, third) = (paint.bytes[0], paint.bytes[1], paint.bytes[2])
            for start in stride(from: 0, to: canvas.count, by: 4) { (canvas[start], canvas[start + 1], canvas[start + 2], canvas[start + 3]) = (first, second, third, 255) }
            return
        }
        for row in 0 ..< height {
            for column in 0 ..< width {
                let place = row * width + column
                let covered = covers.map { UInt16($0[place]) } ?? 255
                guard covered > 0 else { continue }
                var ink = Self.channels(paint.bytes, row * paint.bytesPerRow + column * paint.bytesPerPixel)
                if covered < 255 { ink = Self.scaled(ink, covered) }
                let to = place * 4, open = 255 - ink.w
                switch blend {
                case .normal where open == 0, .copy where covered == 255: break
                case .normal: ink = Self.sum(ink, Self.scaled(Self.channels(canvas, to), open))
                case .copy: ink = Self.sum(ink, Self.scaled(Self.channels(canvas, to), 255 - covered))
                case .erase: ink = Self.scaled(Self.channels(canvas, to), open)
                case .difference: ink = Self.difference(ink, Self.channels(canvas, to))
                }
                canvas[to] = UInt8(truncatingIfNeeded: ink.x)
                canvas[to + 1] = UInt8(truncatingIfNeeded: ink.y)
                canvas[to + 2] = UInt8(truncatingIfNeeded: ink.z)
                canvas[to + 3] = UInt8(truncatingIfNeeded: ink.w)
            }
        }
    }

    private static func product(_ lhs: UInt8, _ rhs: UInt8) -> UInt8 { UInt8((Int(lhs) * Int(rhs) + 127) / 255) }

    private static func channels(_ bytes: [UInt8], _ start: Int) -> SIMD4<UInt16> {
        SIMD4(UInt16(bytes[start]), UInt16(bytes[start + 1]), UInt16(bytes[start + 2]), UInt16(bytes[start + 3]))
    }

    private static func scaled(_ channels: SIMD4<UInt16>, _ factor: UInt16) -> SIMD4<UInt16> {
        let value = channels &* factor &+ 128
        return (value &+ (value &>> 8)) &>> 8
    }

    private static func sum(_ lhs: SIMD4<UInt16>, _ rhs: SIMD4<UInt16>) -> SIMD4<UInt16> { pointwiseMin(lhs &+ rhs, SIMD4(repeating: 255)) }

    private static func difference(_ ink: SIMD4<UInt16>, _ paper: SIMD4<UInt16>) -> SIMD4<UInt16> {
        let shared = pointwiseMin(scaled(ink, paper.w), scaled(paper, ink.w))
        var result = pointwiseMin(ink &+ paper &- shared &* 2, SIMD4(repeating: 255))
        result.w = sum(ink, scaled(paper, 255 - ink.w)).w
        return result
    }
}
#endif
