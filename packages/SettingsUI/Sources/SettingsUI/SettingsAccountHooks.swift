import Foundation
import LoomCore
import SwiftSignalKit
import TelegramContext
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramTheme
import ThemeSettings

extension LoomAppDataAccountHooks {
    /// The account hooks that SettingsUI implements itself: privacy, privacy rules, edit profile, appearance and themes,
    /// settings search, passkeys, message price exceptions. Every app that shows these pages calls this once, after `connect`.
    /// Not here: the hooks that need something outside SettingsUI (solar times and location for the night mode, the hidden
    /// phrase, the passcode form, wallet, calls, the hosts of FeatureScreensUI).
    public mutating func connectSettings(context: any AccountContextProtocol) {
        passkeys = (PasskeysLoomScreens.initial, PasskeysLoomScreens.authorize)
        privacyRule = (PrivacyRuleDraft.observe, PrivacyRuleDraft.select, PrivacyRuleDraft.exceptions, PrivacyRuleDraft.save)
        privacy = (AccountPrivacySession.observe, AccountPrivacySession.open, AccountPrivacySession.refresh, AccountPrivacySession.timeout)
        profile = .init(ProfileMedia.observe, ProfileMedia.perform, ProfileMedia.birthday)
        themeCatalog = AppearanceAssets.observe
        themeCommand = AppearanceAssets.perform
        previewTheme = AppearanceThemeDraft.observe
        applyTheme = AppearanceThemeDraft.apply
        nightThemes = { [weak context] data in context.map { LoomThemeThumbnails.catalog(data, context: $0) } ?? .complete() }
        nightTheme = LoomThemeThumbnails.preferredTheme
        nightModeChanged = settingsNightModeChanged
        settingsCatalog = { [weak context] recent in context.map { SettingsAgentSearch.catalog(context: $0, recent: recent) } ?? .complete() }
        openSetting = { [weak context] id, index, call in
            guard let context else { return call.reply() }
            SettingsAgentSearch.openResult(context: context, id: id, index: index, call: call)
        }
        clearRecentSettings = { [weak context] in context?.engine.clearRecentSettingsSearchItems() }
        themeDraft = { [manager = context.sharedContext.accountManager] call, title in
            if let title { return AppearanceThemeDraft.upload(call, title: title) }
            let palette = theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper)
            let preview = SettingsHooks.shared.themePreviewPNG(palette, theme.wallpaper.wallpaper, theme.backgroundMode)
            return (nil, palette.toString, preview, { cloud in updateThemeInteractivetly(accountManager: manager) { $0.withUpdatedCloudTheme(cloud) } })
        }
        choosePalette = AppearanceThemeDraft.choosePalette
        messagePrivacy = MessageFeeExceptions.commit
        toneTooLarge = { [weak context] size, _ in if let context { SettingsNotices.show("info", ["toneSize", .int(size)], context: context) } }
        notificationAuthorization = (AppActions.perform(.notificationAuthorizationStatus, context) ?? .single(.authorized)) |> map { String(describing: $0) }
    }
}

private func settingsNightModeChanged(_ system: Bool) { nightModeChanged(system) }
