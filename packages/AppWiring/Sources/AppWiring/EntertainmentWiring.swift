import AppAnalytics
import ChannelSettingsUI
import ChatCore
import ChatModeTypes
import EntertainmentUI
import FeatureNavigation
import Foundation
import ImageCanvasUI
import ImageDecodeXPC
import InputDataUI
import LoomCore
import LoomUI
import OnDeviceSpeech
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia

public func entertainmentHooks(launchSendFlight: @escaping (any ChatInteractionProtocol, LoomHost, CGRect, LoomHostLayer?, MediaId) -> Void) -> EntertainmentUIHooks {
    var hooks = EntertainmentUIHooks(launchSendFlight: launchSendFlight)
    hooks.appendPackEmojiWithContext = { interaction, text, analyticsContext in
        if let interaction = interaction as? ChatInteraction {
            interaction.appendTextObserved(text, analyticsContext: analyticsContext)
        } else {
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            _ = interaction.appendText(text.excludingAnalytics, selectedRange: nil)
        }
    }
    hooks.sendPackStickerWithContext = { interaction, file, silent, scheduled, analyticsContext in
        if let interaction = interaction as? ChatInteraction {
            interaction.sendAppFileObserved(file, silent, nil, scheduled, nil, nil, nil, analyticsContext: analyticsContext)
        } else {
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            interaction.sendFile(file, silent: silent, query: nil, scheduled: scheduled, collectionId: nil)
        }
    }
    hooks.sendCreatedStickerWithAnalytics = { interaction, file, analyticsContext, request in
        if let interaction = interaction as? ChatInteraction, let send = interaction.sendCreatedStickerWithAnalytics {
            send(file, analyticsContext, request)
        } else {
            request?.end()
            let presentation = analyticsContext.beginPresentation()
            withExtendedLifetime(presentation) {
                interaction.sendFile(file, silent: false, query: nil, scheduled: false, collectionId: nil)
            }
        }
    }
    hooks.emojiPanelCategories = {
        return EmojiPanelStore.shared.panel().categories
    }
    return hooks
}

public func installEntertainmentActions() {
    AppActions.register(.entertainmentMakeChatInteraction) { ChatInteraction(chatLocation: .peer($1), context: $0) }
    AppActions.register(.entertainmentMakeStickerImage) { presentStickerImageEditor(context: $0, window: $1.0 as? HandlerWindow ?? $0.window, analyticsContext: $1.1, journey: $1.2, doneMenu: $1.3, completion: $1.4) }
    AppActions.register(.forumMakeTopicEmojiPicker) { context, input in
        let (peerId, onPick) = input
        let panel = EmojiesPanel()
        guard let emojis = LoomScreens.controller("entertainment.emojies", context: context, state: ["mode": "forumTopic"], native: ["panel": panel]) as? LoomScreenController else { return nil }
        emojis._frameRect = NSMakeRect(0, 0, context.bindings.rootNavigation().frame.width - 40, 250)
        emojis.loadViewIfNeeded()
        let interactions = EntertainmentInteractions(.emoji, peerId: peerId)
        interactions.sendAnimatedEmoji = { sticker, _, _, _, fromRect in
            onPick(sticker, fromRect)
        }
        guard let chatInteraction = AppActions.perform(.entertainmentMakeChatInteraction, context, peerId) else { return nil }
        panel.update(with: interactions, chatInteraction: chatInteraction)
        return ForumTopicEmojiPicker(controller: emojis, selectLetter: { title, color in
            _ = interactions
            panel.setExternalForumTitle(title, iconColor: color, selectedItem: nil)
        }, selectEmoji: { fileId in
            _ = interactions
            panel.setSelectedItem(.init(source: .custom(fileId), type: .normal))
        })
    }
    AppActions.register(.channelSettingsMakeReactionsEmojiPicker) { context, input in
        let (peerId, initialIds, onPick) = input
        let panel = EmojiesPanel()
        panel.setSelectedItems(initialIds.map { .init(source: .custom($0), type: .normal) })
        guard let created = LoomScreens.controller("entertainment.emojies", context: context, state: ["mode": "channelReactions"], native: ["panel": panel]) as? LoomScreenController,
              let chatInteraction = AppActions.perform(.entertainmentMakeChatInteraction, context, peerId) else { return nil }
        let interactions = EntertainmentInteractions(.emoji, peerId: peerId)
        interactions.sendAnimatedEmoji = { sticker, _, _, _, _ in
            onPick(sticker)
        }
        panel.update(with: interactions, chatInteraction: chatInteraction)
        return ChannelReactionsEmojiPicker(controller: created, setSelectedIds: { ids in
            _ = interactions
            panel.setSelectedItems(ids.map { .init(source: .custom($0), type: .normal) })
        })
    }
}

private func makeWholeStickerImage(_ image: LoomPixelImage) -> Signal<EntertainmentStickerImage?, NoError> {
    return Signal { subscriber in
        var result: EntertainmentStickerImage?
        if let (data, size) = stickerWebP(from: image) {
            let url = URL(fileURLWithPath: NSTemporaryDirectory() + "sticker_\(Int64.random(in: 0 ... Int64.max)).webp")
            if (try? data.write(to: url)) != nil {
                result = EntertainmentStickerImage(url: url, dimensions: PixelDimensions(width: Int32(size.width), height: Int32(size.height)))
            }
        }
        subscriber.putNext(result)
        subscriber.putCompletion()
        return EmptyDisposable
    }
    |> runOn(.concurrentDefaultQueue())
    |> deliverOnMainQueue
}

private func presentStickerImageEditor(context: any AccountContextProtocol, window: HandlerWindow, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney? = nil, doneMenu: ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, completion: @escaping (EntertainmentStickerImage) -> Void) {
    let presentation = analyticsContext.beginPresentation()
    FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts + ["webp"], allowMultiple: false, for: window, analyticsContext: analyticsContext, cancelled: { journey?.cancel() }, completion: { paths in
        defer { withExtendedLifetime(presentation) {} }
        guard let paths else {
            journey?.discard()
            return
        }
        guard let path = paths.first else { journey?.fail(.imageUnreadable); return }
        isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
            guard let image else {
                journey?.fail(.imageUnreadable)
                return
            }
            journey?.imageSelected()
            if #available(macOS 14.0, *) {
                let stickerImage: (URL, CGSize) -> EntertainmentStickerImage = { url, size in
                    return EntertainmentStickerImage(url: url, dimensions: PixelDimensions(width: Int32(size.width), height: Int32(size.height)))
                }
                let menu: ((URL, CGSize, @escaping () -> Void) -> [ContextMenuItem])? = doneMenu.map { doneMenu in
                    return { url, size, close in
                        return doneMenu(stickerImage(url, size), close)
                    }
                }
                let cutout = ImageCutout(image, window: window) { completion(stickerImage($0, $1)) }
                cutout.doneMenu = menu
                cutout.presented = { journey?.editorShown() }
                cutout.cancelled = { journey?.cancel() }
                cutout.prepared = { journey?.editorApplied(mode: $0 ? .cutout : .wholeImage) }
                cutout.failed = { journey?.blocked(.preparation) }
                guard let controller = LoomScreens.modal("imagecanvas.cutout", context: context, state: ["allowsWholeImage": true], native: ["cutout": cutout]) else {
                    journey?.fail(.preparation)
                    presentation.end()
                    return
                }
                controller.screen.analyticsContext = analyticsContext
                let onDeinit = controller.onDeinit
                controller.onDeinit = {
                    onDeinit?()
                    journey?.endEditor()
                    presentation.end()
                }
                LoomScreens.present(controller, for: window, style: .alert)
            } else {
                _ = analyticsContext.preservingPresentation(makeWholeStickerImage(image)).start(next: { result in
                    if let result = result {
                        journey?.preparedWithoutEditor()
                        completion(result)
                    } else {
                        journey?.fail(.preparation)
                    }
                })
            }
        }
    })
}
