import Foundation
import LoomCore

public struct ChatBackgroundPicture {
    public let width: Int
    public let height: Int
    public let rgba: [UInt8]
}

public extension ChatBackground {
    static let maximumPixels = 1 << 23

    func picture(size: CGSize, scale: CGFloat) -> ChatBackgroundPicture? {
        guard size.width.isFinite, size.height.isFinite, scale.isFinite, size.width > 0, size.height > 0, scale > 0 else { return nil }
        let most = (CGFloat(Self.maximumPixels) / size.width / size.height).squareRoot(), isWhole = scale <= most
        func pixels(_ side: CGFloat) -> Int { max(1, Int(isWhole ? (side * scale).rounded() : side * most)) }
        let width = pixels(size.width), height = pixels(size.height)
        guard width <= Self.maximumPixels / height + 1 else { return nil }
        let field = Field(self, size: size, width: width, height: height), veil = pattern.map { Veil($0, under: self, size: size, width: width, height: height) }
        var rgba = [UInt8](repeating: 255, count: width * height * 4), start = 0
        for row in 0 ..< height {
            let shades = veil?.row(row)
            for (column, ink) in field.row(row).enumerated() {
                let color = (shades.map { light(ink, under: $0[column]) } ?? ink) * 255 + 0.5
                for channel in 0 ..< 3 { rgba[start + channel] = UInt8(max(0, min(255, color[channel]))) }
                start += 4
            }
        }
        return ChatBackgroundPicture(width: width, height: height, rgba: rgba)
    }
}

private struct Field {
    private enum Kind {
        case plain(SIMD3<Float>)
        case slope(from: SIMD3<Float>, change: SIMD3<Float>, start: Float, across: Float, down: Float)
        case mesh([SIMD3<Float>], columns: [Tap], rows: [Tap], side: Int)
    }

    private let kind: Kind
    private let width: Int

    init(_ background: ChatBackground, size: CGSize, width: Int, height: Int) {
        self.width = width
        let inks = background.colors.map { SIMD3(Float($0 >> 16 & 255), Float($0 >> 8 & 255), Float($0 & 255)) / 255 }
        switch inks.count {
        case 1:
            kind = .plain(inks[0])
        case 2:
            let (from, to) = LoomWallpaperLayout.points(size: size, rotation: CGFloat(background.rotation))
            let dx = (to.x - from.x) * size.width, dy = (to.y - from.y) * size.height, length = dx * dx + dy * dy
            let across = dx / length * size.width / CGFloat(width), down = dy / length * size.height / CGFloat(height)
            let origin = (from.x * size.width * dx + from.y * size.height * dy) / length
            let start = (across + down) / 2 - origin
            kind = .slope(from: inks[1], change: inks[0] - inks[1], start: Float(start), across: Float(across), down: Float(down))
        default:
            let small = LoomWallpaperGradient.imageSize(size), side = max(1, Int(small.width)), lines = max(1, Int(small.height))
            let bytes = LoomWallpaperGradient.pixels(width: side, height: lines, rowBytes: side * 4, colors: inks.map { [$0.x, $0.y, $0.z] }, positions: LoomWallpaperGradient.positions(0))
            let points = stride(from: 0, to: bytes.count, by: 4).map { start -> SIMD3<Float> in
                SIMD3(Float(bytes[start + 2]), Float(bytes[start + 1]), Float(bytes[start])) / 255
            }
            kind = .mesh(points, columns: Tap.stretching(side, over: width), rows: Tap.stretching(lines, over: height), side: side)
        }
    }

    func row(_ row: Int) -> [SIMD3<Float>] {
        switch kind {
        case let .plain(ink):
            return Array(repeating: ink, count: width)
        case let .slope(from, change, start, across, down):
            let left = start + down * Float(row)
            return (0 ..< width).map { column -> SIMD3<Float> in
                let share: Float = max(0, min(1, left + across * Float(column)))
                return from + change * share
            }
        case let .mesh(points, columns, rows, side):
            let tap = rows[row], upper = tap.first * side, lower = tap.second * side
            let line = (0 ..< side).map { column -> SIMD3<Float> in tap.mix(points[upper + column], points[lower + column]) }
            return columns.map { column -> SIMD3<Float> in column.mix(line[column.first], line[column.second]) }
        }
    }
}

private struct Veil {
    private let lines: [Float]
    private let rows: [Tap?]
    private let clear: Float
    private let width: Int
    private let down: Int

    init(_ pattern: ChatBackgroundPattern, under background: ChatBackground, size: CGSize, width: Int, height: Int) {
        self.width = width
        let tiles = LoomWallpaperLayout.tileRects(bounds: size, image: pattern.size, tiled: background.isTiled)
        let shades = (0 ... 255).map { background.shade(at: Float($0) / 255) }, clear = shades[0]
        func samples(_ source: Int, _ length: CGFloat, _ whole: CGFloat, _ pixels: Int) -> Int {
            max(1, min(16, Int((CGFloat(source) / length * whole / CGFloat(pixels) - 0.01).rounded(.up))))
        }
        let across = samples(pattern.width, tiles[0].width, size.width, width)
        down = samples(pattern.height, tiles[0].height, size.height, height)
        let columns = Tap.covering(tiles.map { $0.minX ..< $0.maxX }, source: pattern.width, over: width * across, length: size.width)
        rows = Tap.covering(tiles.prefix(1).map { size.height - $0.maxY ..< size.height - $0.minY }, source: pattern.height, over: height * down, length: size.height)
        var lines = [Float](repeating: 0, count: width * pattern.height)
        for line in 0 ..< pattern.height {
            let start = line * pattern.width
            for (index, tap) in columns.enumerated() {
                lines[line * width + index / across] += tap.map { $0.mix(shades[Int(pattern.coverage[start + $0.first])], shades[Int(pattern.coverage[start + $0.second])]) } ?? clear
            }
        }
        self.lines = across == 1 ? lines : lines.map { $0 / Float(across) }
        self.clear = clear
    }

    func row(_ row: Int) -> [Float] {
        var sum = [Float](repeating: 0, count: width)
        for tap in rows[row * down ..< (row + 1) * down] {
            let upper = (tap?.first ?? 0) * width, lower = (tap?.second ?? 0) * width
            for column in 0 ..< width { sum[column] += tap?.mix(lines[upper + column], lines[lower + column]) ?? clear }
        }
        return down == 1 ? sum : sum.map { $0 / Float(down) }
    }
}

private struct Tap {
    let first: Int
    let second: Int
    let share: Float

    init(_ place: CGFloat, of count: Int) {
        let place = max(0, min(CGFloat(count - 1), place - 0.5)), whole = Int(place)
        (first, second, share) = (whole, min(count - 1, whole + 1), Float(place - CGFloat(whole)))
    }

    func mix(_ a: Float, _ b: Float) -> Float { a + (b - a) * share }
    func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { a + (b - a) * share }

    static func stretching(_ count: Int, over length: Int) -> [Tap] {
        (0 ..< length).map { Tap((CGFloat($0) + 0.5) / CGFloat(length) * CGFloat(count), of: count) }
    }

    static func covering(_ tiles: [Range<CGFloat>], source count: Int, over pixels: Int, length: CGFloat) -> [Tap?] {
        var index = 0
        return (0 ..< pixels).map { pixel in
            let place = (CGFloat(pixel) + 0.5) / CGFloat(pixels) * length
            while index + 1 < tiles.count, place >= tiles[index].upperBound { index += 1 }
            guard tiles.indices.contains(index), tiles[index].contains(place) else { return nil }
            return Tap((place - tiles[index].lowerBound) / (tiles[index].upperBound - tiles[index].lowerBound) * CGFloat(count), of: count)
        }
    }
}
