#if !canImport(CoreGraphics)
import Foundation
import LoomCore
import PlatformServices

public extension PlatformColor {
    init(_ color: LoomColor) { self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha) }

    var cgColor: LoomColor {
        let color = sRGB
        return LoomColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: color.alpha)
    }
}

public extension PlatformColorSpace {
    init?(_ space: LoomColorSpace) { self = .named(space.name) }

    var cgColorSpace: LoomColorSpace? {
        guard case let .named(name) = self else { return nil }
        return LoomColorSpace(name: name)
    }
}

extension LoomPixelImage: @retroactive PlatformImageSource {
    public var platformImage: PlatformImage { PlatformImage(self) }
}

private func swapRedAndBlue(_ pixels: inout [UInt8]) {
    for index in stride(from: 0, to: pixels.count - 3, by: 4) {
        let first = pixels[index]
        pixels[index] = pixels[index + 2]
        pixels[index + 2] = first
    }
}

public extension PlatformImage {
    init(_ image: LoomPixelImage) {
        let row = image.width * 4
        var bytes: [UInt8] = []
        bytes.reserveCapacity(row * image.height)
        for start in stride(from: 0, to: image.height * image.bytesPerRow, by: image.bytesPerRow) {
            bytes.append(contentsOf: image.pixels[start ..< start + row])
        }
        swapRedAndBlue(&bytes)
        self.init(width: image.width, height: image.height, pixels: PlatformPixels(premultipliedRGBA: Data(bytes)))!
    }

    var cgImage: LoomPixelImage? {
        guard let buffer = storage as? PlatformPixelBuffer, buffer.layout.width == width, buffer.layout.height == height else { return converted }
        return buffer.native(\.image.converted)
    }

    private var converted: LoomPixelImage? {
        guard var bytes = pixels(width: width, height: height, colorSpace: .sRGB).map({ [UInt8]($0.premultipliedRGBA) }) else { return nil }
        swapRedAndBlue(&bytes)
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: bytes)
    }
}
#endif
