import Foundation
import LoomCore
import Postbox
import TelegramCore

struct ClientStoryCaption {
    private static let inset: CGFloat = 10
    private static let lines = 2

    let runs: [ClientRun]

    init(_ text: String, _ entities: [MessageTextEntity]) {
        let paragraphs = ClientParagraph.read(text, entities, side: "")
        runs = paragraphs.enumerated().flatMap { index, paragraph in
            (index > 0 ? [ClientRun(text: "\n", color: "white")] : []) + paragraph.runs.map { run in
                var run = run
                run.color = "white"
                run.underline = run.underline || !run.link.isEmpty
                return run
            }
        }
    }

    func record(_ width: CGFloat, isRevealed: Bool, isAnimated: Bool, more: String, on screen: Screen) -> LoomRecord {
        let limit = width - Self.inset * 2, whole = block(runs, limit, screen), overflows = whole.lines > Self.lines
        var shown = runs, note = Value.null
        if overflows, !isRevealed {
            let run = ClientRun(text: more, weight: "bold", color: "white"), size = block([run], .infinity, screen).size
            shown = cut(whole, limit, reserve: size.width, screen)
            note = ["text": [run.value(more)], "w": .double(Double(size.width.rounded(.up))), "h": .double(Double(size.height.rounded(.up)))]
        }
        let block = shown == runs ? whole : block(shown, limit, screen)
        return [
            "on": .bool(!runs.isEmpty), "revealed": .bool(isRevealed), "animated": .bool(isAnimated), "overflows": .bool(overflows), "serial": .int(isRevealed ? 1 : 0), "appear": .bool(isAnimated),
            "textW": .double(Double(limit)), "textH": .double(Double(block.size.height.rounded(.up))), "text": ClientParagraph(runs: shown).spans(block), "more": note, "headers": [],
            "spoken": .string(runs.map(\.text).joined()),
        ]
    }

    private func block(_ runs: [ClientRun], _ width: CGFloat, _ screen: Screen) -> TextBlock { ClientParagraph(runs: runs).measure(screen, width) }

    private func cut(_ whole: TextBlock, _ limit: CGFloat, reserve: CGFloat, _ screen: Screen) -> [ClientRun] {
        var kept = Self.prefix(runs, whole.start(Self.lines))
        while let last = kept.last {
            let text = last.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty || !last.image.isEmpty else { kept.removeLast(); continue }
            kept[kept.count - 1].text = text + "…"
            let block = block(kept, limit, screen)
            if block.lines <= Self.lines, CGFloat(block.widths.last ?? 0) + reserve + 4 <= limit { return kept }
            kept[kept.count - 1].text = String(text.dropLast())
        }
        return kept
    }

    static func prefix(_ runs: [ClientRun], _ bytes: Int) -> [ClientRun] {
        var left = bytes, kept: [ClientRun] = []
        for var run in runs where left > 0 {
            let size = (run.image.isEmpty ? run.text : ClientRun.object).utf8.count
            if size > left { run.text = String(decoding: run.text.utf8.prefix(left), as: UTF8.self) }
            kept.append(run)
            left -= size
        }
        return kept
    }
}
