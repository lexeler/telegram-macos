import XCTest
import Postbox
import TelegramCore
import RichTextEditorCore
import RichTextEditorViews
@testable import ChatInputPanel

/// What the editor does with each case of `RichText`: it takes the meaning from the one rule that reply quotes and
/// articles use too (MessageTypes, RichTextMeaning), and writes the same meaning back when the text is sent.
final class RichTextEditorMeaningTests: XCTestCase {
    private func page(_ text: RichText) -> InstantPage {
        InstantPage(blocks: [.paragraph(text)], media: [:], isComplete: true, rtl: false, url: "", views: nil)
    }

    private func opened(_ text: RichText) -> [TextRun] {
        guard case let .paragraph(paragraph)? = richTextDocument(from: page(text)).blocks.first else { return [] }
        return paragraph.runs
    }

    /// The text as it goes out after the person has opened it and sent it again without any change.
    private func sentAgain(_ text: RichText) -> RichText? {
        let outgoing = richTextOutgoing(from: page(text))
        guard case let .paragraph(sent)? = richTextInstantPage(from: outgoing.blocks, media: outgoing.media)?.blocks.first else { return nil }
        return sent
    }

    func testAMarkSurvivesOpeningTheText() {
        let runs = opened(.concat([.plain("a "), .marked(.plain("marked"))]))
        XCTAssertEqual(runs.map(\.text), ["a ", "marked"])
        XCTAssertNil(runs[0].attributes.highlight)
        XCTAssertNotNil(runs[1].attributes.highlight)
    }

    func testSubscriptAndSuperscriptSurviveOpeningTheText() {
        let runs = opened(.concat([.plain("x"), .superscript(.plain("2")), .subscript(.plain("i"))]))
        XCTAssertEqual(runs.map(\.text), ["x", "2", "i"])
        XCTAssertNil(runs[0].attributes.baselineOffset)
        XCTAssertGreaterThan(runs[1].attributes.baselineOffset ?? 0, 0)
        XCTAssertLessThan(runs[2].attributes.baselineOffset ?? 0, 0)
    }

    func testEMailAndPhoneLinksSurviveOpeningTheText() {
        let runs = opened(.concat([.email(text: .plain("write"), email: "a@b.c"), .phone(text: .plain("call"), phone: "+123")]))
        XCTAssertEqual(runs.map(\.attributes.link), ["mailto:a@b.c", "tel:+123"])
    }

    func testAMentionNameIsALinkOnlyForARealUserId() {
        XCTAssertEqual(opened(.textMentionName(text: .plain("Ann"), peerId: 7)).map(\.attributes.link), ["tg://user?id=7"])
        for id: Int64 in [0, -1, 1 << 52] {
            let runs = opened(.textMentionName(text: .plain("Ann"), peerId: id))
            XCTAssertEqual(runs.map(\.text), ["Ann"])
            XCTAssertEqual(runs.map(\.attributes.link), [nil], "\(id)")
        }
    }

    func testLinksFoundInTheTextStayTextBecauseTheyAreFoundAgainWhenTheTextGoesOut() {
        let found: [RichText] = [.textAutoUrl(text: .plain("telegram.org")), .textAutoEmail(text: .plain("a@b.c")), .textAutoPhone(text: .plain("+123")),
                                 .textMention(text: .plain("@a")), .textHashtag(text: .plain("#a")), .textBotCommand(text: .plain("/a")),
                                 .textCashtag(text: .plain("$A")), .textTonAddress(text: .plain("EQ1")), .textBankCard(text: .plain("4242"))]
        for text in found {
            let runs = opened(text)
            XCTAssertEqual(runs.map(\.text), [text.plainText], "\(text)")
            XCTAssertEqual(runs.map(\.attributes.link), [nil], "\(text)")
            XCTAssertEqual(sentAgain(text), .plain(text.plainText), "\(text)")
        }
    }

    func testADateKeepsItsLink() {
        let runs = opened(.textDate(text: .plain("noon"), date: 1_700_000_000, format: nil))
        XCTAssertEqual(runs.map(\.attributes.link), ["tg://timestamp?t=1700000000"])
    }

    func testAnEmojiWithoutAltTextIsAnAtomWithoutAltText() {
        let runs = opened(.textCustomEmoji(fileId: 4, alt: ""))
        XCTAssertEqual(runs.map(\.text), ["\u{FFFC}"])
        XCTAssertNil(runs.first?.attributes.emoji?.altText)
    }

    func testFormulaAndButtonStayAtoms() {
        let button = InstantPageButton(text: .plain("Open"), action: .url("https://telegram.org"), color: nil)
        let runs = opened(.concat([.formula(latex: "x^2"), .textButton(button)]))
        XCTAssertEqual(runs.map(\.text), ["\u{FFFC}", "\u{FFFC}"])
        XCTAssertEqual(runs[0].attributes.formula, "x^2")
        XCTAssertNotNil(runs[1].attributes.button)
    }

    // MARK: sending the text again

    func testAnUntouchedTextGoesOutWithTheSameMeaning() {
        let text = RichText.concat([
            .plain("a "), .marked(.plain("m")), .superscript(.plain("2")), .subscript(.plain("i")),
            .email(text: .plain("mail"), email: "a@b.c"), .phone(text: .plain("call"), phone: "+123"),
            .textMentionName(text: .plain("Ann"), peerId: 7), .textDate(text: .plain("noon"), date: 1_700_000_000, format: nil),
            .url(text: .plain("site"), url: "https://telegram.org", webpageId: nil),
        ])
        XCTAssertEqual(sentAgain(text), text)
    }

    func testAnInvalidMentionNameDoesNotGoOutAsAnAddress() {
        XCTAssertEqual(sentAgain(.textMentionName(text: .plain("Ann"), peerId: 0)), .plain("Ann"))
    }

    func testALinkWrittenInTheEditorAsMailtoOrTelGoesOutAsEMailOrPhone() {
        var attributes = CharacterAttributes.plain
        attributes.link = "mailto:a@b.c"
        var phone = CharacterAttributes.plain
        phone.link = "tel:+123"
        let blocks: [RichTextOutgoingBlock] = [.paragraph(ParagraphBlock(id: .generate(), style: .body, runs: [TextRun(text: "mail", attributes: attributes), TextRun(text: "call", attributes: phone)]))]
        guard case let .paragraph(sent)? = richTextInstantPage(from: blocks, media: [:])?.blocks.first else { return XCTFail("no paragraph") }
        XCTAssertEqual(sent, .concat([.email(text: .plain("mail"), email: "a@b.c"), .phone(text: .plain("call"), phone: "+123")]))
    }

    func testAShiftedBaselineGoesOutAsSubscriptOrSuperscriptAndZeroGoesOutAsPlainText() {
        var up = CharacterAttributes.plain, down = CharacterAttributes.plain, flat = CharacterAttributes.plain
        up.baselineOffset = 6
        down.baselineOffset = -4
        flat.baselineOffset = 0
        let blocks: [RichTextOutgoingBlock] = [.paragraph(ParagraphBlock(id: .generate(), style: .body, runs: [TextRun(text: "u", attributes: up), TextRun(text: "d", attributes: down), TextRun(text: "f", attributes: flat)]))]
        guard case let .paragraph(sent)? = richTextInstantPage(from: blocks, media: [:])?.blocks.first else { return XCTFail("no paragraph") }
        XCTAssertEqual(sent, .concat([.superscript(.plain("u")), .subscript(.plain("d")), .plain("f")]))
    }

    func testDeepNestingOpensWithoutStopping() {
        var text = RichText.plain("deep")
        for index in 0 ..< 300 { text = index.isMultiple(of: 3) ? .marked(text) : (index % 3 == 1 ? .textAutoUrl(text: text) : .superscript(text)) }
        XCTAssertEqual(opened(text).map(\.text), ["deep"])
    }
}
