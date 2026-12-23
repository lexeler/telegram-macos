import Foundation
import InputDataUI
import InputView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore

public enum NewTodoSourceType: Equatable {
    case create
    case edit(Message, taskId: Int32?)
    case addOption(Message)
}

public extension NewTodoSourceType {
    func modal(_ interaction: any NewPollChatInteraction) -> LoomScreenModal? {
        let original: LoomRecord?
        switch self {
        case .create:
            return LoomScreens.modal("poll.newtodo", context: interaction.pollContext, native: ["rewrite": ChecklistRewrite(interaction)], onResult: { value in
                guard let media = NewTodoDraft.media(value) else { return }
                interaction.sendPollMedias([media], ChatTextInputState(), false, nil, false, nil, false, nil, false)
            })
        case let .edit(message, taskId): original = NewTodoDraft.original(message, append: false, taskId: taskId)
        case let .addOption(message): original = NewTodoDraft.original(message, append: true)
        }
        return original.flatMap { LoomScreens.modal("poll.newtodo", context: interaction.pollContext, state: ["original": .record($0)]) }
    }
}

private final class ChecklistRewrite: LoomScreenLibrary {
    private let interaction: any NewPollChatInteraction
    private var pending: (id: UUID, request: MetaDisposable, removeGlow: (() -> Void)?)?

    init(_ interaction: any NewPollChatInteraction) { self.interaction = interaction }
    deinit { cancel() }

    func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] value in
            guard let self, let screen else { return }
            if case let .record(draft) = value { run(draft, screen: screen) } else { cancel() }
        }
    }

    private func cancel() {
        guard let pending else { return }
        self.pending = nil
        pending.request.dispose()
        pending.removeGlow?()
    }

    private func run(_ data: LoomRecord, screen: LoomScreenController) {
        cancel()
        let reply: (Value) -> Void = { [weak screen] result in
            DispatchQueue.main.async { [weak screen] in _ = screen?.handle("rewriteFinished", [result]) }
        }
        guard let title = data["title"]?.asString, let tasks = data["tasks"]?.asList,
              LoomInputRichText.messageEntities(title, data["titleEntities"]).isEmpty else { return reply(.null) }
        let options = tasks.compactMap { task -> String? in
            guard case let .record(fields) = task, let text = fields["text"]?.asString,
                  LoomInputRichText.messageEntities(text, fields["entities"]).isEmpty else { return nil }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let payload = PollAgentPayload(kind: "checklist", question: title.trimmingCharacters(in: .whitespacesAndNewlines), options: options, questionLimit: data["titleLimit"]?.asInt ?? 32, optionLimit: data["taskTextLimit"]?.asInt ?? 64)
        guard options.count == tasks.count, let encoded = payload.encoded,
              let signal = PollResultsHooks.shared.agentRewrite?(interaction.pollContext.peerId.toInt64(), interaction.pollPeerId, encoded) else {
            reply(.null)
            return
        }

        let id = UUID()
        let request = MetaDisposable()
        let removeGlow: (() -> Void)?
        if let view = screen.loomView, let card = view.element(id: "titleCard"),
           case let rect = view.rect(of: card), rect.width > 0, view.visibleRect.contains(rect) {
            removeGlow = PollResultsHooks.shared.agentGlow?(view, rect, 10)
        } else {
            removeGlow = nil
        }
        pending = (id, request, removeGlow)
        let finish: (Value) -> Void = { [weak self] result in
            guard let self, self.pending?.id == id else { return }
            self.cancel()
            reply(result)
        }
        request.set((signal |> take(1) |> deliverOnMainQueue).start(next: { text in
            guard text != encoded, let rewritten = payload.decode(text) else {
                finish(.null)
                return
            }
            finish(.record(["title": .string(rewritten.question), "tasks": .list(rewritten.options.map(Value.string))]))
        }, completed: {
            finish(.null)
        }))
    }
}
