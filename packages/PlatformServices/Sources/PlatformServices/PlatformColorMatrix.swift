public struct PlatformColorMatrix: Hashable {
    public static let divisor: Int32 = 1024
    public let rows: [[Double]]

    public init(rows: [[Double]]) { self.rows = rows }

    public func coefficients(channels: [Int]) -> [Int16] {
        var coefficients = [Int16](repeating: 0, count: 16)
        for source in 0 ..< 3 {
            for destination in 0 ..< 3 {
                coefficients[source * 4 + destination] = Int16((rows[channels[destination]][channels[source]] * Double(PlatformColorMatrix.divisor)).rounded())
            }
        }
        coefficients[15] = Int16(PlatformColorMatrix.divisor)
        return coefficients
    }

    /// Multiplies the colors of BGRA pixels that lie without gaps between rows. Alpha stays as it is.
    public func multiply(bgra pixels: inout [UInt8]) {
        let weights = coefficients(channels: [2, 1, 0]).map(Int32.init)
        let (bb, bg, br) = (weights[0], weights[1], weights[2])
        let (gb, gg, gr) = (weights[4], weights[5], weights[6])
        let (rb, rg, rr) = (weights[8], weights[9], weights[10])
        let half = PlatformColorMatrix.divisor / 2
        for start in stride(from: 0, to: pixels.count - pixels.count % 4, by: 4) {
            let b = Int32(pixels[start]), g = Int32(pixels[start + 1]), r = Int32(pixels[start + 2])
            guard b | g | r != 0 else { continue }
            let blue: Int32 = b * bb + g * gb + r * rb
            let green: Int32 = b * bg + g * gg + r * rg
            let red: Int32 = b * br + g * gr + r * rr
            pixels[start] = UInt8(clamping: (blue + half) / PlatformColorMatrix.divisor)
            pixels[start + 1] = UInt8(clamping: (green + half) / PlatformColorMatrix.divisor)
            pixels[start + 2] = UInt8(clamping: (red + half) / PlatformColorMatrix.divisor)
        }
    }
}
