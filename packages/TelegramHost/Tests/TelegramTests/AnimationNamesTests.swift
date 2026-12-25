import Foundation
import IsolatedProcess
import LocalAnimations
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import LottiePlayer
import PlatformServices
import XCTest

final class AnimationNamesTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL

    private func matches(_ pattern: String, in text: String) throws -> [String] {
        try NSRegularExpression(pattern: pattern).matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
    }

    private func documents() throws -> [URL] {
        let packages = Self.root.appendingPathComponent("packages")
        let folders = try FileManager.default.contentsOfDirectory(atPath: packages.path).filter { $0 != "Loom" }.map { packages.appendingPathComponent($0 + "/Sources") } + [Self.root.appendingPathComponent("skins")]
        return folders.flatMap { FileManager.default.enumerator(at: $0, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [] }
            .filter { $0.pathExtension == "loom" && !$0.lastPathComponent.hasSuffix(".test.loom") }
    }

    func testEveryAnimationNameInTheDocumentsHasAFile() throws {
        let animations = Set(LocalAnimatedSticker.allCases.map(\.rawValue))
        var found: Set<String> = [], missing: Set<String> = []
        for document in try documents() {
            let text = try String(contentsOf: document, encoding: .utf8)
            let literals = try matches(#""lottie:(?!data:)(\w+)[:"]"#, in: text) + matches(#"\b(?:lottie\w*|hoverLottie)"?: "(\w+)""#, in: text)
            for literal in literals {
                let built = literal.hasSuffix("_") ? animations.filter { $0.hasPrefix(literal) } : [literal]
                if built.isEmpty { missing.insert(document.lastPathComponent + ": " + literal) }
                found.formUnion(built)
                for name in built where LocalAnimatedSticker(rawValue: name)?.data == nil { missing.insert(document.lastPathComponent + ": " + name) }
            }
        }
        XCTAssertEqual(missing.sorted(), [])
        XCTAssertTrue(found.isSuperset(of: ["login_airplane", "menu_smile", "menu_speaker", "dice_roll", "premium_gift_3"]), "\(found.sorted())")
    }

    func testEveryAnimationOfTheCodeHasAFileExceptTwoThatTheAppNoLongerHas() {
        XCTAssertEqual(LocalAnimatedSticker.allCases.filter { $0.data == nil }.map(\.rawValue).sorted(), ["sad", "success"])
        XCTAssertNotNil(Bundle.main.url(forResource: "archiveAvatar", withExtension: "json"))
    }

    func testAMenuIconRestsInItsColorAndPlaysOnceUnderThePointer() throws {
        let platform = Platform.current, renderer = makeLottieRenderer
        defer {
            Platform.install(platform)
            makeLottieRenderer = renderer
        }
        Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Bundle.main.bundleURL)))
        LottieRemoteHooks.install()
        let frames = MenuIconFrames { image in LoomColorSpace(name: LoomColorSpace.sRGB).map { (Data(image.pixels), $0) } }
        var made: [LoomHostedLayer] = []
        let window = LoomViewWindow(size: CGSize(width: 60, height: 60))
        let view = LoomView(
            document: try LoomCompiler.compile("state suffix = \"\"\nMedia(\"lottie:menu_smile:menu\" + suffix).frame(width: 18, height: 18).color(\"#ff0000\")"),
            context: LoomUIContext(theme: .light, localize: { $0 }),
            frame: window.root.bounds,
            layers: { element in
                let layer = LocalAnimationLayers.make(element, menuIcons: frames, playsOnHover: { true })
                layer.map { made.append($0) }
                return layer
            },
            trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        XCTAssertEqual(made.count, 1)
        let icon = try XCTUnwrap((made.first?.mountLayer as? SimpleLayer)?.sublayers?.first)
        func pictures(_ seconds: Double) -> [LoomPixelImage] {
            var seen: [LoomPixelImage] = []
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.004))
                view.updateNow()
                if let image = (icon.sublayers?.last?.contents ?? icon.contents) as? LoomPixelImage, seen.last !== image { seen.append(image) }
            }
            return seen
        }
        let still = pictures(3)
        XCTAssertEqual(still.count, 1)
        let picture = try XCTUnwrap(still.first), opaque = stride(from: 0, to: picture.pixels.count, by: 4).filter { picture.pixels[$0 + 3] == 255 }
        XCTAssertFalse(opaque.isEmpty)
        XCTAssertTrue(opaque.allSatisfy { Array(picture.pixels[$0 ..< $0 + 3]) == [0, 0, 255] })
        view.runtime.set("suffix", .string(":hot"))
        XCTAssertGreaterThan(pictures(4).count, 5)
        XCTAssertEqual(pictures(1).count, 1)
        XCTAssertEqual(made.count, 1)
    }
}
