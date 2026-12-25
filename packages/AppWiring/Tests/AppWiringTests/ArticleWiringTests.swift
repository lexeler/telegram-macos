import AppWiring
import CodeHighlightXPC
import Foundation
import InAppSettings
@testable import InstantPageRendering
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import TelegramCore
import XCTest

final class ArticleWiringTests: XCTestCase {
    override func setUp() {
        super.setUp()
        AppHooks.install()
    }

    private func items(_ blocks: [InstantPageBlock], keys: [String: PlatformColor] = [:]) -> [InstantPageV2LaidOutItem] {
        let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)
        let theme = instantPageThemeForType(.light, settings: .defaultSettings)
        return layoutInstantPageV2(webpage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(content)), instantPage: page, boundingWidth: 320, horizontalInset: 0, theme: theme, codeSyntaxThemeKeys: keys).items
    }

    private func texts(_ items: [InstantPageV2LaidOutItem]) -> [InstantPageTextItem] {
        items.compactMap { if case let .text(item) = $0 { item.textItem } else { nil } }
    }

    private func check(_ formula: InstantPageMathRenderResult, line: UInt = #line) throws {
        let image = try XCTUnwrap(formula.image.cgImage, line: line)
        XCTAssertEqual(formula.image.size, formula.size, line: line)
        XCTAssertGreaterThan(formula.ascent, 0, line: line)
        let pixels = try XCTUnwrap(Platform.current.image(image)?.pixels(width: image.width, height: image.height, colorSpace: .sRGB)?.premultipliedRGBA, line: line)
        let ink = stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 128 }.count
        XCTAssertGreaterThan(ink, 20, line: line)
        XCTAssertLessThan(ink, pixels.count / 8, line: line)
    }

    func testAnArticleDrawsItsFormulas() throws {
        let items = items([.paragraph(.concat([.plain("Energy is "), .formula(latex: "E = mc^2"), .plain(".")])), .formula(latex: "\\frac{a + b}{c}")])
        let inline = texts(items).flatMap(\.lines).flatMap(\.formulaItems)
        XCTAssertEqual(inline.count, 1)
        try inline.forEach { try check($0.attachment.rendered) }
        let own = items.compactMap { if case let .formula(item) = $0 { item } else { nil } }
        XCTAssertEqual(own.count, 1)
        try own.forEach { try check($0.attachment.rendered) }
    }

    func testAFormulaThatCannotBeReadStaysText() {
        let items = items([.paragraph(.formula(latex: "\\frac{a")), .formula(latex: "\\nothing{b}")])
        XCTAssertEqual(texts(items).map(\.text.string), ["\\frac{a", "\\nothing{b}"])
        XCTAssertTrue(texts(items).flatMap(\.lines).flatMap(\.formulaItems).isEmpty)
    }

    func testCodeInAnArticleGetsItsColours() throws {
        let helpers = HeadlessIsolatedHelpers(), platform = Platform.current, code = "let answer = \(Int.random(in: 1 ... .max))"
        helpers.handle(IsolatedHelper.codeHighlight.name) { _, answer in answer(.reply(Data([0, 0, 0, 0, 3, 0, 0, 0]) + Self.word(CodeHighlightTokenKind.keyword.rawValue))) }
        Platform.install(Platform.headless(isolatedHelpers: helpers))
        defer { Platform.install(platform) }
        let key = PlatformColor(red: 1, green: 0.5, blue: 0), coloured = expectation(forNotification: instantPageCodeHighlightDidUpdate, object: nil)
        func colours() -> [PlatformColor]? {
            let font = LoomFont.code(13)
            return InstantPageHooks.shared.highlightCode(code, "swift", false, .black, font, font, font, ["keyword": key])?.spans.map(\.color)
        }
        XCTAssertNil(colours())
        wait(for: [coloured], timeout: 10)
        XCTAssertEqual(colours(), [key])
    }

    private static func word(_ value: UInt32) -> Data { Data((0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
}
