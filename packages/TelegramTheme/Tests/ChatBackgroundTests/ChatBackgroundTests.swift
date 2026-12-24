@testable import ChatBackground
import LoomCore
import XCTest

final class ChatBackgroundTests: XCTestCase {
    private let colors: [UInt32] = [0xdbddbb, 0x6ba587, 0xd5d88d, 0x88b884]

    private func pattern(_ width: Int = 9, _ height: Int = 17, size: CGSize = CGSize(width: 400, height: 800)) -> ChatBackgroundPattern {
        var state: UInt32 = 7
        let coverage = (0 ..< width * height).map { _ -> UInt8 in
            state = state &* 1_664_525 &+ 1_013_904_223
            return UInt8(state >> 24)
        }
        return ChatBackgroundPattern(coverage: coverage, width: width, height: height, size: size)!
    }

    private func reference(_ background: ChatBackground, _ size: CGSize, _ x: Double, _ y: Double) -> [Double] {
        func ink(_ color: UInt32) -> [Double] { [16, 8, 0].map { Double(color >> $0 & 255) / 255 } }
        func smooth(_ u: Double, _ v: Double, _ width: Int, _ height: Int, _ value: (Int, Int) -> Double) -> Double {
            func at(_ column: Double, _ row: Double) -> Double { value(Int(min(max(column, 0), Double(width - 1))), Int(min(max(row, 0), Double(height - 1)))) }
            let left = (u - 0.5).rounded(.down), top = (v - 0.5).rounded(.down), dx = u - 0.5 - left, dy = v - 0.5 - top
            return (at(left, top) * (1 - dx) + at(left + 1, top) * dx) * (1 - dy) + (at(left, top + 1) * (1 - dx) + at(left + 1, top + 1) * dx) * dy
        }
        let width = Double(size.width), height = Double(size.height), inks = background.colors.map(ink)
        var color = inks[0]
        if inks.count == 2 {
            let (from, to) = LoomWallpaperLayout.points(size: size, rotation: CGFloat(background.rotation))
            let start = (Double(from.x) * width, Double(from.y) * height), way = ((Double(to.x) - Double(from.x)) * width, (Double(to.y) - Double(from.y)) * height)
            let part = min(1, max(0, ((x - start.0) * way.0 + (y - start.1) * way.1) / (way.0 * way.0 + way.1 * way.1)))
            color = (0 ..< 3).map { inks[1][$0] * (1 - part) + inks[0][$0] * part }
        } else if inks.count > 2 {
            let small = LoomWallpaperGradient.imageSize(size), w = Int(small.width), h = Int(small.height)
            let bytes = LoomWallpaperGradient.pixels(width: w, height: h, rowBytes: w * 4, colors: inks.map { $0.map(Float.init) }, positions: LoomWallpaperGradient.positions(0))
            color = (0 ..< 3).map { channel in smooth(x / width * Double(w), y / height * Double(h), w, h) { Double(bytes[($1 * w + $0) * 4 + 2 - channel]) / 255 } }
        }
        guard let pattern = background.pattern else { return color }
        let tiles = LoomWallpaperLayout.tileRects(bounds: size, image: pattern.size, tiled: inks.count > 1)
        guard let tile = tiles.first(where: { x >= Double($0.minX) && x < Double($0.maxX) }) else { return color }
        let top = height - Double(tile.maxY)
        let share = min(1, Double(background.intensity) / 100)
        let black = smooth((x - Double(tile.minX)) / Double(tile.width) * Double(pattern.width), (y - top) / Double(tile.height) * Double(pattern.height), pattern.width, pattern.height) {
            let mark = Double(pattern.coverage[$1 * pattern.width + $0]) / 255
            if inks.count == 1 { return 1 - (1 - mark) * (background.isDark ? share : 1) }
            return background.isDark ? 1 - mark + mark * mark * (1 - share) : mark * share
        }
        return color.map { below in
            inks.count == 1 || background.isDark ? below * (1 - black) : below * (1 - black) + below * below * black
        }
    }

    func testAPictureIsThePlainMixOfItsColorsAndPattern() throws {
        for (count, rotation) in [(1, 0), (2, 0), (2, 45), (2, 225), (3, 0), (4, 0)] as [(Int, Int32)] {
            for isDark in [false, true] {
                for (size, scale) in [(CGSize(width: 310, height: 120), 1), (CGSize(width: 77, height: 620), 1.5), (CGSize(width: 270, height: 90), 2)] as [(CGSize, CGFloat)] {
                    for pattern in [nil, pattern()] {
                        let background = ChatBackground(colors: Array(colors.prefix(count)), rotation: rotation, pattern: pattern, intensity: 70, isDark: isDark)
                        let picture = try XCTUnwrap(background.picture(size: size, scale: scale))
                        XCTAssertEqual([picture.width, picture.height], [Int((size.width * scale).rounded()), Int((size.height * scale).rounded())])
                        var worst = 0.0
                        for row in stride(from: 0, to: picture.height, by: 13) {
                            for column in stride(from: 0, to: picture.width, by: 7) {
                                let expected = reference(background, size, (Double(column) + 0.5) / Double(picture.width) * Double(size.width), (Double(row) + 0.5) / Double(picture.height) * Double(size.height))
                                let start = (row * picture.width + column) * 4
                                for channel in 0 ..< 3 { worst = max(worst, abs(Double(picture.rgba[start + channel]) - expected[channel] * 255)) }
                                XCTAssertEqual(picture.rgba[start + 3], 255)
                            }
                        }
                        XCTAssertLessThanOrEqual(worst, 1, "\(count) colors, \(rotation) degrees, dark \(isDark), scale \(scale)")
                    }
                }
            }
        }
    }

    func testThePatternRepeatsWithoutASeam() throws {
        for scale in [1, 1.5, 2] as [CGFloat] {
            let size = CGSize(width: 750, height: 200), step = Int(250 * scale)
            let picture = try XCTUnwrap(ChatBackground(colors: [0x88b884, 0x88b884], pattern: pattern()).picture(size: size, scale: scale))
            for row in stride(from: 0, to: picture.height, by: 41) {
                let line = Array(picture.rgba[row * picture.width * 4 ..< (row + 1) * picture.width * 4])
                XCTAssertEqual(Array(line[..<(step * 4)]), Array(line[(step * 4) ..< (step * 8)]))
                XCTAssertEqual(Array(line[..<(step * 4)]), Array(line[(step * 8)...]))
            }
            let full = ChatBackgroundPattern(coverage: Array(repeating: 255, count: 4), width: 2, height: 2, size: ChatBackgroundPattern.usualSize)
            let even = try XCTUnwrap(ChatBackground(colors: [0x88b884, 0x88b884], pattern: full).picture(size: CGSize(width: 503, height: 77), scale: scale))
            XCTAssertEqual(Set(stride(from: 0, to: even.rgba.count, by: 4).map { even.rgba[$0] }).count, 1)
        }
    }

    func testAShrunkPatternIsAveraged() throws {
        let stripes = try XCTUnwrap(ChatBackgroundPattern(coverage: (0 ..< 800 * 1600).map { $0 % 2 == 0 ? 255 : 0 }, width: 800, height: 1600, size: CGSize(width: 400, height: 800)))
        let picture = try XCTUnwrap(ChatBackground(colors: [0xffffff, 0xffffff], pattern: stripes, intensity: 100, isDark: true).picture(size: CGSize(width: 400, height: 800), scale: 1))
        XCTAssertEqual(Set(stride(from: 0, to: picture.rgba.count, by: 4).map { picture.rgba[$0] }), [128])
    }

    func testTheRulesOfTheMacApp() {
        XCTAssertEqual([nil, 0, -40, 40].map(ChatBackground.strength), [50, 0, 40, 40])
        XCTAssertEqual([(false, 1), (false, 2), (true, 1), (true, 4)].map { ChatBackground.isInverted(isDark: $0.0, colorCount: $0.1) }, [true, false, true, true])
        XCTAssertEqual(ChatBackground(colors: []).colors, [0])
        XCTAssertEqual(ChatBackground(colors: [0xff123456, 1, 2, 3, 4]).colors, [0x123456, 1, 2, 3])
    }

    func testSizesThatCannotBeDrawnOrAreTooLarge() throws {
        let background = ChatBackground(colors: colors, pattern: pattern())
        for (width, height, scale) in [(0, 10, 1), (10, -1, 1), (.nan, 10, 1), (10, .infinity, 1), (10, 10, 0), (10, 10, .nan), (1e12, 1, 1)] as [(CGFloat, CGFloat, CGFloat)] {
            XCTAssertNil(background.picture(size: CGSize(width: width, height: height), scale: scale))
        }
        let picture = try XCTUnwrap(ChatBackground(colors: [1]).picture(size: CGSize(width: 5120, height: 2880), scale: 2))
        XCTAssertLessThanOrEqual(picture.width * picture.height, ChatBackground.maximumPixels)
        XCTAssertEqual(Double(picture.width) / Double(picture.height), 5120.0 / 2880, accuracy: 0.01)
    }

    #if !os(macOS)
    private func builtin() throws -> Data {
        var folder = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        while folder.path != "/", !FileManager.default.fileExists(atPath: folder.appendingPathComponent("Resources/data").path) { folder.deleteLastPathComponent() }
        return try Data(contentsOf: folder.appendingPathComponent("Resources/data/builtin-wallpaper-svg"))
    }

    func testTheBuiltInPatternDarkensTheGradient() throws {
        let pattern = try XCTUnwrap(ChatBackgroundPattern(svg: builtin())), size = CGSize(width: 320, height: 400)
        XCTAssertEqual([pattern.width, pattern.height], [400, 800])
        let inked = pattern.coverage.filter { $0 > 127 }.count
        XCTAssertTrue((pattern.coverage.count / 20 ..< pattern.coverage.count / 2).contains(inked), "\(inked)")
        let plain = try XCTUnwrap(ChatBackground(colors: ChatBackground.dayClassicColors).picture(size: size, scale: 1))
        let day = try XCTUnwrap(ChatBackground(colors: ChatBackground.dayClassicColors, pattern: pattern).picture(size: size, scale: 1))
        let night = try XCTUnwrap(ChatBackground(colors: ChatBackground.dayClassicColors, pattern: pattern, isDark: true).picture(size: size, scale: 1))
        XCTAssertTrue(zip(plain.rgba, day.rgba).allSatisfy { $0 >= $1 && Int($0) - Int($1) <= 33 })
        XCTAssertTrue(zip(plain.rgba, day.rgba).contains { Int($0) - Int($1) > 20 })
        XCTAssertTrue(night.rgba.enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element <= 112 })
        XCTAssertGreaterThan(night.rgba.enumerated().filter { $0.offset % 4 != 3 && $0.element == 0 }.count, 320 * 400)
    }

    func testAPatternFileHasLimits() throws {
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 4 8\"><path d=\"M0 0h2v8H0z\"/></svg>"
        let half = try XCTUnwrap(ChatBackgroundPattern(svg: Data(svg.utf8), size: CGSize(width: 4, height: 8), scale: 2))
        XCTAssertEqual(half.coverage, (0 ..< 16).flatMap { _ in [255, 255, 255, 255, 0, 0, 0, 0] as [UInt8] })
        XCTAssertNil(ChatBackgroundPattern(svg: Data()))
        XCTAssertNil(ChatBackgroundPattern(svg: Data("no picture".utf8)))
        XCTAssertNil(ChatBackgroundPattern(svg: Data([0x1f, 0x8b, 1, 2, 3])))
        XCTAssertNil(ChatBackgroundPattern(svg: Data(repeating: 32, count: ChatBackgroundPattern.maximumBytes + 1)))
        for (size, scale) in [(CGSize(width: 0, height: 8), 1), (CGSize(width: 400, height: 4097), 1), (CGSize(width: 400, height: 2049), 2), (CGSize(width: 4, height: 8), 0.5), (CGSize(width: 4, height: 8), .nan)] as [(CGSize, CGFloat)] {
            XCTAssertNil(ChatBackgroundPattern(svg: Data(svg.utf8), size: size, scale: scale))
        }
    }
    #endif

    func testAPictureIsMixedOnceAndTheLastSizeWins() {
        var jobs: [() -> Void] = [], shown = 0
        let pictures = ChatBackgroundPictures(limit: 1000, mix: { jobs.append($0) }, deliver: { $0() }, ready: { shown += 1 })
        func request(_ side: CGFloat, _ color: UInt32 = 1) -> ChatBackgroundPictures.Request { .init(ChatBackground(colors: [color]), size: CGSize(width: side, height: side), scale: 1) }
        XCTAssertNil(pictures.picture(request(10)))
        for side in [10, 11, 12, 13] as [CGFloat] { XCTAssertNil(pictures.picture(request(side))) }
        XCTAssertEqual(jobs.count, 1)
        jobs.removeFirst()()
        XCTAssertEqual([jobs.count, shown], [1, 1])
        XCTAssertEqual(pictures.picture(request(13))?.width, 10)
        jobs.removeFirst()()
        XCTAssertEqual([jobs.count, shown], [0, 2])
        XCTAssertEqual(pictures.picture(request(13))?.width, 13)
        XCTAssertEqual(jobs.count, 0)
        XCTAssertNil(pictures.picture(request(10, 2)))
        jobs.removeFirst()()
        XCTAssertLessThanOrEqual(pictures.bytes, 1000)
        XCTAssertEqual(pictures.picture(request(10, 2))?.width, 10)
        XCTAssertNil(pictures.picture(request(100)))
        jobs.removeFirst()()
        XCTAssertEqual(shown, 3)
    }

    func testMixingStaysAwayFromTheMainThread() {
        let arrived = expectation(description: "picture")
        var pictures: ChatBackgroundPictures!
        let request = ChatBackgroundPictures.Request(ChatBackground(colors: colors, pattern: pattern()), size: CGSize(width: 90, height: 60), scale: 1)
        pictures = ChatBackgroundPictures {
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertNotNil(pictures.picture(request))
            arrived.fulfill()
        }
        XCTAssertNil(pictures.picture(request))
        wait(for: [arrived], timeout: 20)
    }
}
