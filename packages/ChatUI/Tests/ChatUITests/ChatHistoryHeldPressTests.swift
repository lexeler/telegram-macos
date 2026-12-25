import ChatHistoryModel
import Foundation
import InputDataUI
import LoomUI
import TelegramTheme
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testAHeldButtonOutlivesAnOlderMessageButNotItsOwn() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            let frame = CGRect(x: 0, y: 0, width: 460, height: 400)
            func row(_ id: Int32, _ text: String, button: Bool = false) throws -> ChatCompactTextItem {
                let message = plainTextMessage(chat: peer, id: id, text: text).withUpdatedAttributes(button ? [resizeMarkup(actionTitle: "Details", inline: true)] : [])
                let item = try XCTUnwrap(ChatCompactTextItem(frame.size, entry: cardEntry(message), interaction: interaction, presentation: theme, channelCommentButton: false))
                _ = item.makeSize(frame.width)
                return item
            }
            for isRemoved in [false, true] {
                let window = UITestBootstrap.window(size: frame.size, deferred: false)
                defer { window.close() }
                let model = ChatLoomHistoryModel(frame: frame)
                let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: interaction.context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, bubbleShape: .direct))
                window.mount(model.container)
                let item = try row(2, "Choose one", button: true)
                model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, item)], updated: [], state: .down(false)))
                let view = try XCTUnwrap(host.list.loomView)
                view.updateNow()
                let button = try XCTUnwrap(host.list.drawnPressable(key: host.list.key(for: item), id: "mk0_1")), rect = view.rect(of: button)
                let point = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
                var calls = 0
                interaction.requestMessageActionCallback = { _, _, _ in calls += 1 }
                _ = host.list.handleNative(window.mouseEvent(.mouseDown, at: point))
                if isRemoved {
                    model.merge(with: ChatHistoryTransition(deleted: [0], inserted: [], updated: []))
                } else {
                    model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(1, try row(1, "An older message"))], updated: []))
                }
                view.updateNow()
                _ = host.list.handleNative(window.mouseEvent(.mouseUp, at: point))
                XCTAssertEqual(calls, isRemoved ? 0 : 1)
            }
        }
    }
}
