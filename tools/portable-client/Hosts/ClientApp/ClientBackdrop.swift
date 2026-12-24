import CLoomHost
import Foundation
import LoomCore
import Svg
import ThemeSettings

struct ClientBackdrop: Equatable {
    static var current = ClientBackdrop([])
    static var folder: URL?
    private static var pictures: [Bool: ClientImage] = [:]

    let colors: [UInt32]
    let rotation: Int32
    let darkens: Bool?

    init(_ colors: [UInt32], rotation: Int32? = nil, darkens: Bool? = nil) { (self.colors, self.rotation, self.darkens) = (colors.prefix(4).map { $0 & 0xff_ffff }, rotation ?? 0, darkens) }

    static func builtin(isDark: Bool) -> ClientBackdrop { ClientBackdrop(BuiltinWallpaper.colors, darkens: isDark) }

    var pattern: WallpaperPattern? {
        guard let darkens else { return nil }
        let size = BuiltinWallpaper.size, intensity = Int(BuiltinWallpaper.intensity)
        return WallpaperPattern(BuiltinWallpaper.file, LoomRecord(["patternSize": .list([.double(size.width), .double(size.height)]), "intensity": .int(intensity), "invert": .bool(darkens)]), colors: colors.count, dark: darkens)
    }

    func draw(_ canvas: Canvas, _ rect: CGRect, _ radii: Radii = Radii()) {
        let inks = colors.map { Ink(rgb: $0) }
        switch inks.count {
        case 0, 1: canvas.fill(rect, radii, inks.first ?? Ink(rgb: 0))
        case 2:
            let (from, to) = LoomWallpaperLayout.points(size: rect.size, rotation: CGFloat(rotation))
            func point(_ share: CGPoint) -> CGPoint { CGPoint(x: share.x * rect.width, y: share.y * rect.height) }
            canvas.fill(rect, radii, nil, gradient: Painter.linear(point(from), point(to), [(0, inks[1]), (1, inks[0])], rect.size))
        default:
            let size = LoomWallpaperGradient.imageSize(rect.size)
            guard size.width > 0, size.height > 0 else { return }
            let picture = WallpaperMotion.picture(size, inks.map { [Float($0.r), Float($0.g), Float($0.b)] }, LoomWallpaperGradient.positions(0))
            canvas.pixels(picture.bgra, width: picture.width, rect, picture: picture.frame(over: rect), radii)
        }
        guard let pattern, let picture = Self.picture(isDark: !pattern.blends), let blend = WallpaperPattern.blend, case let tiles = pattern.tiles(BuiltinWallpaper.size, in: rect), let first = tiles.first else { return }
        guard pattern.blends else { return canvas.clipping(rect, radii) { clipped in tiles.forEach { picture.draw(clipped, $0) } } }
        canvas.pattern(picture.id, blend, rect, tile: first, columns: tiles.count, radii, opacity: pattern.opacity)
    }

    private static func picture(isDark: Bool) -> ClientImage? {
        if let known = pictures[isDark] { return known.bytes > 0 ? known : nil }
        let picture = ClientImage(), file = folder?.appendingPathComponent(BuiltinWallpaper.file)
        pictures[isDark] = picture
        DispatchQueue.global(qos: .userInitiated).async {
            guard let image = file.flatMap({ try? Data(contentsOf: $0) }).flatMap({ createSvgImageNano($0, BuiltinWallpaper.size, nil) }) else { return Log.warn("no pattern for the chat background") }
            var pixels = image.pixels
            if isDark { for alpha in stride(from: 3, to: pixels.count, by: 4) { pixels[alpha] = UInt8((BuiltinWallpaper.darkness(over: Float(pixels[alpha]) / 255) * 255).rounded()) } }
            DispatchQueue.main.async { picture.show(image.width, image.height, pixels); loom_host_redraw() }
        }
        return nil
    }
}
