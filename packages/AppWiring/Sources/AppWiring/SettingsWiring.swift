import ChatCore
import ChatHistoryModel
import ChatUI
import Foundation
import InAppSettings
import LoomCore
import PlatformServices
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme

extension ChatLoomAppearancePreview: @retroactive AppearanceDrawnPreview {
    public func update(messages: [Message], bubbled: Bool, presentation: TelegramPresentationTheme) {
        let entries: [ChatHistoryEntry] = messages.map { message in
            .MessageEntry(
                message, MessageIndex(message), true, bubbled ? .bubble : .list,
                .Full(rank: nil, rankType: .none, header: .normal), nil,
                ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings)
            )
        }
        update(entries: entries, presentation: presentation)
    }
}

/// The hooks of `SettingsUI`, set the same way by every app. What an app has to give is what only it can do:
/// run an in-app link, find the instant view of an address and show the state of its updates. The Mac adds its drawn effects
/// (`makeRevealEffect`, `makeStatusOverlayEffect`, `makeAvatarVideoLayer`) to the result before it calls `install`.
public enum SettingsWiring {
    public static func hooks(executeInAppLink: @escaping (AboutInAppLink) -> Void,
                             resolveInstantViewUrl: @escaping (Account, String) -> Signal<SettingsSearchInAppLinkValue, NoError>,
                             instantViewInAppLink: @escaping (String, TelegramMediaWebpage, String?) -> SettingsSearchInAppLinkValue,
                             appUpdateState: @escaping () -> Signal<Value?, NoError>?) -> SettingsHooks {
        var hooks = SettingsHooks(themePreviewPNG: { Platform.current.pngData(AppTheme.preview($0, wallpaper: $1, backgroundMode: $2)) },
                                  executeInAppLink: executeInAppLink, resolveInstantViewUrl: resolveInstantViewUrl,
                                  instantViewInAppLink: instantViewInAppLink, appUpdateState: appUpdateState)
        hooks.makeDrawnChatPreview = { context, accent in
            let interaction = ChatInteraction(chatLocation: .peer(accent ? PeerId(0) : context.peerId), context: context, isLogInteraction: !accent, disableSelectAbility: true)
            return ChatLoomAppearancePreview(interaction: interaction, layout: accent ? .accent : .settings)
        }
        hooks.makeThemeChatPreview = { context, editing in
            let interaction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context, isLogInteraction: false, disableSelectAbility: true)
            return ChatLoomAppearancePreview(interaction: interaction, layout: editing ? .editor : .theme)
        }
        return hooks
    }

    /// Installs the hooks. Call it once, on the main thread, before a settings page opens.
    public static func install(_ settings: SettingsHooks) {
        SettingsHooks.install(settings)
    }
}
