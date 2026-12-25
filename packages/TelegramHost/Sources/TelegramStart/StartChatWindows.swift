import AppWiring
import Foundation
import InputDataUI
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import ThemeSettings

final class StartChatWindows {
    private struct Key: Hashable {
        let peerId: PeerId
        let account: AccountRecordId
    }

    private final class Opened {
        let context: StartContext
        let navigation: LoomNavigationHost
        let subscriptions = DisposableSet()
        init(_ context: StartContext, _ navigation: LoomNavigationHost) { (self.context, self.navigation) = (context, navigation) }
    }

    private var opened: [Key: Opened] = [:]

    var count: Int { opened.count }

    func context(of peerId: PeerId, account: AccountRecordId) -> StartContext? { opened[Key(peerId: peerId, account: account)]?.context }

    func open(_ peerId: PeerId, from parent: StartContext, environment: LoomUIEnvironment) {
        let key = Key(peerId: peerId, account: parent.account.id)
        if let existing = opened[key] { return existing.navigation.window?.makeKeyAndOrderFront(nil) ?? () }
        guard let window = Hosts.current.documentWindow(name: "Telegram.Chat", title: "", size: CGSize(width: 500, height: 600), minimum: CGSize(width: 400, height: 550)) as? PortableWindow else { return }
        let context = StartContext(parent.account, shared: parent.sharedContext, window: window, environment: environment, isExternal: true)
        let navigation = LoomNavigationHost(LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as? LoomScreenHost ?? LoomScreenHost(), window)
        let closed = LoomNavigationHost(LoomScreenHost(), window)
        context.bindings = AccountContextBindings(rootNavigation: { [weak navigation] in navigation ?? closed }, mainController: { [weak parent] in parent?.bindings.mainController() ?? LoomScreenHost() },
                                                  globalSearch: { _, _, _ in }, entertainment: { LoomScreenHost() }, switchSplitLayout: { _ in }, needFullsize: {})
        let chat = Opened(context, navigation)
        opened[key] = chat
        chat.subscriptions.add((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [weak window] peer in window?.setTitle(peer?._asPeer().displayTitle ?? "") }))
        chat.subscriptions.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak window, weak navigation] in
            window?.root.backgroundColor = $0.presentation.colors.background.cgColor
            navigation?.applyAppearance($0.presentation)
        }))
        window.closeInterceptor = { [weak self] in
            self?.close(key)
            return true
        }
        window.presentDocument(navigation, installHandlers: {})
    }

    func closeAll() { Array(opened.keys).forEach(close) }

    private func close(_ key: Key) {
        guard let window = opened.removeValue(forKey: key) else { return }
        window.subscriptions.dispose()
        let host = window.navigation.window
        host?.closeInterceptor = nil
        host?.removeAllHandlers(for: window.navigation)
        host?.orderOut(nil)
        window.context.cleanup()
    }
}
