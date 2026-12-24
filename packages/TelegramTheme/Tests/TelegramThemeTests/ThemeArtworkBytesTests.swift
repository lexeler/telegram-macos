#if !canImport(CoreGraphics)
import Colors; import Foundation
import LoomCore; import LoomGeometry; import LoomUI
import XCTest
@testable import TelegramTheme

final class ThemeArtworkBytesTests: XCTestCase {
    private func assertSameBytes(_ size: CGSize, _ layers: [ThemeArtworkLayer], rotated: Bool = false, scale: CGFloat, _ name: @autoclosure () -> String) {
        let expected = referenceArtwork(size, layers, rotated: rotated, scale: scale)
        let actual = renderThemeArtwork(size, layers, rotated: rotated, scale: scale)
        XCTAssertEqual([actual.width, actual.height], [expected.width, expected.height], name())
        XCTAssertTrue(actual.pixels == expected.pixels, "\(name()) \(size) at \(scale), rotated \(rotated)")
    }

    func testRandomLayersKeepTheirBytes() {
        var dice = Dice()
        for round in 0 ..< 1500 {
            let scale = dice.pick([1, 1.25, 1.5, 2, 3] as [CGFloat])
            let size = CGSize(width: dice.pick([0, 0.5, 1, 7, 10.5, 13, 16, 24] as [CGFloat]), height: dice.pick([0, 0.5, 1, 7, 10.5, 13, 16, 24] as [CGFloat]))
            let canvas = LoomPictureDrawing(size: size, scale: scale)
            let layers = (0 ... dice.below(5)).map { _ in dice.layer(size, width: canvas.pixelWidth, height: canvas.pixelHeight) }
            assertSameBytes(size, layers, rotated: dice.below(2) == 0, scale: scale, "round \(round)")
        }
    }

    func testStretchedMasksKeepTheirBytes() {
        var dice = Dice()
        for scale in [1, 1.25, 1.5, 2, 3] as [CGFloat] {
            for source in [1, 2, 3, 5, 8] {
                for times in [1, 1.5, 2, 3, 4, 7, 8, 16] as [CGFloat] {
                    let size = CGSize(width: (CGFloat(source) * times).rounded(.up) / scale, height: (CGFloat(source + 1) * times).rounded(.up) / scale)
                    let mask = dice.picture(source, source + 1)
                    for rotated in [false, true] {
                        assertSameBytes(size, [.mask(mask), .fill(PlatformColor(0x0088ff).cgColor)], rotated: rotated, scale: scale, "mask of \(source) stretched \(times) times")
                    }
                }
            }
        }
    }

    func testShippedPicturesKeepTheirBytes() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        let svg = try Data(contentsOf: root.appendingPathComponent("Resources/data/builtin-wallpaper-svg"))
        let pattern = try XCTUnwrap(themeVectorPixels(svg, CGSize(width: 90, height: 185)))
        let black = PlatformColor.black
        for scale in [1, 2] as [CGFloat] {
            assertSameBytes(pattern.size, [.fill(black.cgColor), .mask(pattern), .clear, .fill(black.withAlphaComponent(0.5).cgColor)], scale: scale, "dark pattern")
            for name in ["GiftRibbon", "group_call_share_screen"] {
                let file = try Data(contentsOf: root.appendingPathComponent("packages/TelegramTheme/Sources/TelegramTheme/Icons/\(name).svg"))
                let icon = try XCTUnwrap(themeVectorPixels(file, CGSize(width: 24 * scale, height: 24 * scale)), name)
                let size = CGSize(width: CGFloat(icon.width) / scale, height: CGFloat(icon.height) / scale)
                assertSameBytes(size, [.mask(icon), .fill(PlatformColor(0x2ea6ff).cgColor)], scale: scale, name)
                assertSameBytes(CGSize(width: 35, height: 35), [.shape(#"<circle cx="17.5" cy="17.5" r="17.5"/>"#, PlatformColor(0x2ea6ff)), .image(icon, CGRect(x: 5, y: 5, width: 25, height: 25))], scale: scale, "\(name) on a circle")
                assertSameBytes(CGSize(width: 24, height: 24), [.gradient(premiumGradient, cornerRadius: 5), .imageCutout(icon, CGRect(x: 2, y: 2, width: 20, height: 20))], scale: scale, "\(name) cut out")
            }
        }
    }
}

private struct Dice {
    private var state: UInt64 = 7

    mutating func below(_ count: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(count))
    }

    mutating func pick<Value>(_ values: [Value]) -> Value { values[below(values.count)] }

    mutating func picture(_ width: Int, _ height: Int) -> LoomPixelImage {
        let bytesPerRow = width * 4 + below(2) * 8
        let bytes = (0 ..< bytesPerRow * height).map { _ in below(2) == 0 ? pick([0, 0, 255, 255, 1, 127, 128, 254] as [UInt8]) : UInt8(below(256)) }
        return LoomPixelImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: bytes)!
    }

    mutating func color() -> PlatformColor {
        PlatformColor(UInt32(below(0x1000000))).withAlphaComponent(pick([0, 1, 1, 0.5, 0.05, 0.7]))
    }

    mutating func layer(_ size: CGSize, width: Int, height: Int) -> ThemeArtworkLayer {
        let fitting = picture(pick([1, width, width, 1 + below(width), width + 1 + below(width)]), pick([1, height, height, 1 + below(height), height + 1 + below(height)]))
        let x = below(Int(size.width) + 1), y = below(Int(size.height) + 1)
        let shape = below(2) == 0 ? "<rect x=\"\(x / 2)\" y=\"\(y / 2)\" width=\"\(x)\" height=\"\(y)\" rx=\"2\"/>" : "<ellipse cx=\"\(x)\" cy=\"\(y)\" rx=\"\(size.width / 2)\" ry=\"\(size.height / 3)\"/>"
        let frame = pick([CGRect(origin: .zero, size: size), CGRect(x: x, y: y, width: x, height: 0), CGRect(x: -3.5, y: 2.25, width: size.width, height: size.height),
                          CGRect(x: size.width + 1, y: 0, width: 4, height: 4)])
        switch below(11) {
        case 0: return .shape(shape, color(), copy: below(2) == 0)
        case 1: return .clip(shape)
        case 2: return .mask(fitting)
        case 3: return .difference
        case 4: return .fill(color().cgColor)
        case 5: return .clear
        case 6: return .stroke(color(), lineWidth: CGFloat(1 + below(3)), inset: CGFloat(below(3)))
        case 7: return .gradient([color(), color()], cornerRadius: below(2) == 0 ? nil : CGFloat(below(8)))
        case 8: return .image(fitting, frame)
        case 9: return .imageCutout(fitting, frame)
        default: return .fill(color().cgColor)
        }
    }
}

private func referenceArtwork(_ size: CGSize, _ layers: [ThemeArtworkLayer], rotated: Bool, scale: CGFloat) -> LoomPixelImage {
    var canvas = ReferenceCanvas(size: size, scale: scale, rotated: rotated)
    layers.forEach { canvas.draw($0) }
    return canvas.image
}

private extension LoomPictureDrawing {
    mutating func stencil(_ image: LoomPixelImage, in rect: CGRect) {
        clip(to: rect, mask: image)
        fill(rect, .black)
    }
}

private struct ReferenceCanvas {
    enum Blend { case normal, copy, difference, erase }

    private let size: CGSize
    private let scale: CGFloat
    private let rotated: Bool
    private let width: Int
    private let height: Int
    private var pixels: [UInt8]
    private var coverage: [UInt8]?
    private var isFlipped = false
    private var blend = Blend.normal

    init(size: CGSize, scale: CGFloat, rotated: Bool) {
        let blank = LoomPictureDrawing(size: size, scale: scale)
        (self.size, self.scale, self.rotated, width, height) = (size, blank.scale, rotated, blank.pixelWidth, blank.pixelHeight)
        pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    private var bounds: CGRect { CGRect(origin: .zero, size: size) }
    var image: LoomPixelImage { LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels)! }

    mutating func draw(_ layer: ThemeArtworkLayer) {
        switch layer {
        case let .shape(svg, color, copy):
            guard let mask = shapeMask(svg) else { return }
            composite(picture { $0.fill($0.bounds, color.cgColor) }, copy ? .copy : .normal, mask: mask)
        case let .clip(svg):
            if let mask = shapeMask(svg) { clip(mask) }
        case let .mask(image):
            if rotated { isFlipped.toggle() }
            clip(alpha(of: picture { $0.stencil(image, in: $0.bounds) }))
        case .difference:
            blend = .difference
        case let .fill(color):
            composite(picture { $0.fill($0.bounds, color) }, blend)
        case .clear:
            composite(picture { $0.fill($0.bounds, .black) }, .erase)
        case let .stroke(color, lineWidth, inset):
            let outer = alpha(of: picture { $0.fillEllipse(bounds.insetBy(dx: inset - lineWidth / 2, dy: inset - lineWidth / 2), .black) })
            let inner = alpha(of: picture { $0.fillEllipse(bounds.insetBy(dx: inset + lineWidth / 2, dy: inset + lineWidth / 2), .black) })
            composite(picture { $0.fill($0.bounds, color.cgColor) }, blend, mask: zip(outer, inner).map { Self.product($0, 255 - $1) })
        case let .gradient(colors, cornerRadius):
            let mask = cornerRadius.flatMap { shapeMask("<rect width=\"\(size.width)\" height=\"\(size.height)\" rx=\"\($0)\"/>") }
            let start = CGPoint(x: 0, y: cornerRadius == nil ? 0 : size.height), end = CGPoint(x: cornerRadius == nil ? 0 : size.width, y: size.height)
            composite(picture(flipped: isFlipped != rotated) { $0.fillGradient(colors.map(\.cgColor), from: start, to: end) }, blend, mask: mask)
        case let .image(source, frame):
            composite(picture(flipped: isFlipped != rotated) { $0.draw(source, in: frame) }, blend)
        case let .imageCutout(source, frame):
            composite(picture(flipped: isFlipped != rotated) { $0.stencil(source, in: frame) }, .erase)
        }
    }

    private func picture(flipped: Bool? = nil, _ draw: (inout LoomPictureDrawing) -> Void) -> LoomPixelImage? {
        var drawing = LoomPictureDrawing(size: size, scale: scale)
        if flipped ?? isFlipped { drawing.mirror(vertically: true) }
        draw(&drawing)
        return drawing.image()
    }

    private func shapeMask(_ svg: String) -> [UInt8]? {
        ThemeShapeMasks.shared.mask(svg, size: size, scale: scale).map { mask in alpha(of: picture { $0.draw(mask, in: $0.bounds) }) }
    }

    private func alpha(of image: LoomPixelImage?) -> [UInt8] {
        guard let image, image.width == width, image.height == height else { return [UInt8](repeating: 0, count: width * height) }
        return (0 ..< height).flatMap { row in (0 ..< width).map { image.pixels[row * image.bytesPerRow + $0 * 4 + 3] } }
    }

    private mutating func clip(_ mask: [UInt8]) {
        coverage = coverage.map { zip($0, mask).map(Self.product) } ?? mask
    }

    private mutating func composite(_ source: LoomPixelImage?, _ blend: Blend, mask: [UInt8]? = nil) {
        guard let source, source.width == width, source.height == height else { return }
        for row in 0 ..< height {
            for column in 0 ..< width {
                let place = row * width + column
                let covered = Self.product(coverage?[place] ?? 255, mask?[place] ?? 255)
                guard covered > 0 else { continue }
                let from = row * source.bytesPerRow + column * 4, to = place * 4
                let sourceAlpha = Self.product(source.pixels[from + 3], covered), alpha = pixels[to + 3]
                for channel in 0 ..< 4 {
                    let ink = Self.product(source.pixels[from + channel], covered), paper = pixels[to + channel]
                    pixels[to + channel] = switch blend {
                    case .normal: Self.sum(ink, Self.product(paper, 255 - sourceAlpha))
                    case .copy: Self.sum(ink, Self.product(paper, 255 - covered))
                    case .erase: Self.product(paper, 255 - sourceAlpha)
                    case .difference where channel == 3: Self.sum(ink, Self.product(paper, 255 - sourceAlpha))
                    case .difference: Self.difference(ink, paper, min(Self.product(ink, alpha), Self.product(paper, sourceAlpha)))
                    }
                }
            }
        }
    }

    private static func product(_ lhs: UInt8, _ rhs: UInt8) -> UInt8 { UInt8((Int(lhs) * Int(rhs) + 127) / 255) }
    private static func sum(_ lhs: UInt8, _ rhs: UInt8) -> UInt8 { UInt8(min(255, Int(lhs) + Int(rhs))) }
    private static func difference(_ ink: UInt8, _ paper: UInt8, _ shared: UInt8) -> UInt8 { UInt8(max(0, min(255, Int(ink) + Int(paper) - 2 * Int(shared)))) }
}
#endif
