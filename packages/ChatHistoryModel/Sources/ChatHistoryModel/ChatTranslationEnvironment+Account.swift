import FoundationUtils
import InAppSettings
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

extension ChatLiveTranslateContext {
    public convenience init(peerId: PeerId, context: any AccountContextProtocol, visit: (from: String, to: String)? = nil, visibleHistory: Signal<[Message], NoError>? = nil) {
        let accountManager = context.sharedContext.accountManager
        self.init(peerId: peerId, environment: ChatTranslationEnvironment(
            account: context.account, engine: context.engine, settings: baseAppSettings(accountManager: accountManager), language: appearanceSignal |> map(\.languageCode), baseLanguage: { appAppearance.languageCode },
            isAvailable: { (AppConfigTranslateState(rawValue: context.appConfiguration.getStringValue("translations_auto_enabled", orElse: "enabled")) ?? .disabled).canTranslate }, isPremium: { $0.isPremium },
            countPaywall: { _ = updateBaseAppSettingsInteractively(accountManager: accountManager) { $0.withUpdatedPaywall($0.paywall?.increase() ?? .initialize()) }.start() },
            summaryFailed: { LoomAppUI.toast($0 == .limitExceeded ? L.login.floodWait : L.unscoped.unknownError, for: context.window) }), visit: visit, visibleHistory: visibleHistory)
    }
}
