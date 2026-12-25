import AppAnalytics
import ChatListUI
import InputDataUI
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import Strings
import TelegramContext

public struct MainWindowKeys {
    public var quickSwitcher: (PlatformInputEvent?) -> KeyHandlerResult = { _ in .rejected }
    public var globalSearch: (PlatformInputEvent?) -> Void = { _ in }
    public var accounts: () -> Void = {}
    public var savedMessages: () -> Void = {}
    public var chats: () -> Void = {}
    public var calls: () -> Void = {}
    public var settings: () -> Void = {}
    public var shortcuts: () -> Void = {}
    public var chat: (_ index: Int, _ force: Bool) -> Void = { _, _ in }

    public init() {}

    public init<Context: AccountContextProtocol>(context: Context, shell: MainShellCore<Context>, window: HandlerWindow, isLocked: @escaping () -> Bool = { false }) {
        quickSwitcher = { [weak window, weak context] event in
            guard let window, let context, !isLocked() else { return .rejected }
            let notices = LoomModals.controllers(in: window).filter(\.redirectMouseAfterClosing)
            notices.forEach { $0.close() }
            guard !LoomModals.has(in: window) else { return .rejected }
            guard notices.isEmpty else { return window.perform(shortcut: "quick_search", event: event) }
            LoomScreens.open("quick.switcher", context: context)
            return .invoked
        }
        globalSearch = { [weak shell] event in
            if event?.kind == .keyDown { Analytics.shared.send(AnalyticsEvents.shortcutUse(shortcut: .globalSearch)) }
            shell?.focusSearch(animated: true)
        }
        accounts = { [weak context] in context.map { _ = LoomScreens.open("quick.switcher", context: $0, state: ["mode": .string("accounts")]) } }
        savedMessages = { [weak context] in
            guard let context else { return }
            LoomScreens.open("chat.screen", context: context, state: ["peerId": .int(Int(context.peerId.toInt64()))], presentation: .push, navigation: context.bindings.rootNavigation())
        }
        chats = { [weak shell] in shell?.showChatList() }
        calls = { [weak shell] in shell?.showCalls() }
        settings = { [weak shell] in shell?.showPreferences() }
        shortcuts = { [weak context] in context.map { _ = LoomScreens.open("settings.shortcuts", context: $0, presentation: .push) } }
        chat = { [weak shell] in shell?.openChat($0, force: $1) }
    }

    public static func install<Context: AccountContextProtocol>(in window: HandlerWindow, owner: AnyObject, context: Context, shell: MainShellCore<Context>, isLocked: @escaping () -> Bool = { false }) {
        MainWindowKeys(context: context, shell: shell, window: window, isLocked: isLocked).install(in: window, owner: owner)
    }

    public func install(in window: HandlerWindow, owner: AnyObject) {
        let keys = self
        window.set(shortcut: "quick_search", with: owner) { keys.quickSwitcher($0) }
        for (command, action) in [("global_search", { keys.globalSearch($0) }), ("switch_account", { _ in keys.accounts() }), ("open_saved_messages", { _ in keys.savedMessages() }),
                             ("show_chats", { _ in keys.chats() }), ("show_calls", { _ in keys.calls() }), ("show_settings", { _ in keys.settings() })] as [(String, (PlatformInputEvent?) -> Void)] {
            window.set(shortcut: command, with: owner, priority: command == "switch_account" ? .supreme : .low) { event in
                action(event)
                return .invoked
            }
        }
        let digits: [KeyboardKey] = [.One, .Two, .Three, .Four, .Five, .Six, .Seven, .Eight, .Nine]
        for (force, row, modifiers) in [(false, digits, PlatformModifierFlags.command), (true, digits + [.Minus], [.command, .option])] {
            for (index, key) in row.enumerated() {
                window.set(key, .command, with: owner) { event in
                    guard Self.pressed(event, modifiers) else { return .rejected }
                    keys.chat(index, force)
                    return .invoked
                }
            }
        }
        window.set(.Slash, .command, with: owner) { event in
            guard Self.pressed(event, .command) else { return .rejected }
            keys.shortcuts()
            return .invoked
        }
    }

    private static func pressed(_ event: PlatformInputEvent, _ modifiers: PlatformModifierFlags) -> Bool {
        event.modifiers.intersection([.command, .control, .option, .shift]) == modifiers
    }
}
