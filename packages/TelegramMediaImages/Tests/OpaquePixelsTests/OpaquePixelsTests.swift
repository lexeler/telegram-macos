import XCTest
@testable import OpaquePixels

private struct Random: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

private func reference(_ pixels: [UInt8], width: Int, bytesPerRow: Int) -> Bool {
    !stride(from: 3, to: pixels.count, by: 4).contains { $0 % bytesPerRow < width * 4 && pixels[$0] < 255 }
}

final class OpaquePixelsTests: XCTestCase {
    func testOpaqueAndSeeThroughPixels() {
        let width = 5, height = 4, bytesPerRow = 24
        var pixels = [UInt8](repeating: 255, count: bytesPerRow * height)
        XCTAssertTrue(OpaquePixels.isOpaque(pixels, width: width, bytesPerRow: bytesPerRow))
        for index in [3, 19, 3 * bytesPerRow + 3, 3 * bytesPerRow + 19, 2 * bytesPerRow + 11] {
            var copy = pixels
            copy[index] = 254
            XCTAssertFalse(OpaquePixels.isOpaque(copy, width: width, bytesPerRow: bytesPerRow), "\(index)")
        }
        pixels[23] = 0
        pixels[bytesPerRow + 23] = 0
        XCTAssertTrue(OpaquePixels.isOpaque(pixels, width: width, bytesPerRow: bytesPerRow))
    }

    func testShortLastRowAndMissingBytes() {
        let width = 4, bytesPerRow = 20
        var pixels = [UInt8](repeating: 255, count: 3 * bytesPerRow + 7)
        XCTAssertTrue(OpaquePixels.isOpaque(pixels, width: width, bytesPerRow: bytesPerRow))
        pixels[3 * bytesPerRow + 3] = 9
        XCTAssertFalse(OpaquePixels.isOpaque(pixels, width: width, bytesPerRow: bytesPerRow))
        XCTAssertTrue(OpaquePixels.isOpaque([], width: width, bytesPerRow: bytesPerRow))
        XCTAssertTrue(OpaquePixels.isOpaque([255, 255, 255], width: width, bytesPerRow: bytesPerRow))
    }

    func testSameAnswersAsTheOldFormula() {
        var random = Random(state: 0x0A9E)
        var seeThrough = 0
        for _ in 0 ..< 100_000 {
            let width = Int.random(in: 1 ... 40, using: &random)
            let bytesPerRow = width * 4 + Int.random(in: 0 ... 11, using: &random) - (Int.random(in: 0 ..< 8, using: &random) == 0 ? Int.random(in: 1 ... width * 4 - 1, using: &random) : 0)
            let height = Int.random(in: 1 ... 12, using: &random)
            let count = max(0, height * bytesPerRow + Int.random(in: -bytesPerRow ... 9, using: &random))
            var pixels = [UInt8](repeating: 255, count: count)
            for index in pixels.indices where index % 4 != 3 { pixels[index] = UInt8.random(in: 0 ... 255, using: &random) }
            if count > 3, Int.random(in: 0 ..< 4, using: &random) != 0 {
                let row = Int.random(in: 0 ..< count / max(bytesPerRow, 1) + 1, using: &random)
                let spots = [0, 3, min(bytesPerRow, width * 4) - 1, width * 4 - 1, bytesPerRow - 1, bytesPerRow, Int.random(in: 0 ..< bytesPerRow, using: &random)]
                let index = row * bytesPerRow + spots[Int.random(in: 0 ..< spots.count, using: &random)]
                let extreme = Int.random(in: 0 ..< 3, using: &random) == 0
                if pixels.indices.contains(index) { pixels[index] = extreme ? 0 : UInt8.random(in: 0 ... 254, using: &random) }
                if Int.random(in: 0 ..< 3, using: &random) == 0 { pixels[count - 1] = 7 }
                if Int.random(in: 0 ..< 3, using: &random) == 0 { pixels[3] = 254 }
            }
            let expected = reference(pixels, width: width, bytesPerRow: bytesPerRow)
            if !expected { seeThrough += 1 }
            XCTAssertEqual(OpaquePixels.isOpaque(pixels, width: width, bytesPerRow: bytesPerRow), expected, "width \(width) stride \(bytesPerRow) count \(count)")
        }
        XCTAssertGreaterThan(seeThrough, 20_000)
        XCTAssertLessThan(seeThrough, 90_000)
    }
}
