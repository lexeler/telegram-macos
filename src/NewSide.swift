import Foundation
import Postbox
import Shared
import SwiftSignalKit
import TelegramCore
import WebAppState

struct NewStorage {
    let secrets: RecordingSecrets
    let uuids: [String]
    func account(_ index: Int, _ active: [Int]) -> WebAppSecureStorage.Account {
        .init(uuid: .single(uuids[index]), activeUuids: .single(Set(active.map { uuids[$0] })), displayName: .single("Bot \(index + 1)"), secrets: secrets)
    }
    func set(_ i: Int, _ a: [Int], _ bot: PeerId, _ key: String, _ value: String?) -> String { wait(WebAppSecureStorage.setValue(account: account(i, a), botId: bot, key: key, value: value)) }
    func get(_ i: Int, _ a: [Int], _ bot: PeerId, _ key: String) -> String { wait(WebAppSecureStorage.getValue(account: account(i, a), botId: bot, key: key)) }
    func check(_ i: Int, _ a: [Int], _ bot: PeerId, _ key: String) -> String { wait(WebAppSecureStorage.checkRestoreAvailability(account: account(i, a), botId: bot, key: key) |> map { $0.map { "\($0.uuid) \($0.accountName)" }.joined(separator: ",") }) }
    func transfer(_ i: Int, _ a: [Int], _ bot: PeerId, _ from: String) -> String { wait(WebAppSecureStorage.transferAllValues(account: account(i, a), fromUuid: from, botId: bot)) }
    func clear(_ i: Int, _ a: [Int], _ bot: PeerId) -> String { wait(WebAppSecureStorage.clearStorage(account: account(i, a), botId: bot)) }
}

final class NewRecents {
    private let state = BrowserRecentApps()
    func add(_ tab: BrowserTabData) { state.add(WebappRecentlyUsed(tabdata: tab), verifyAgeBot: "age") }
    func setExternal(_ id: BrowserTabData.Unique, _ external: WebpageModalState) { state.setExternalState(id, external: external) }
    func external(_ id: BrowserTabData.Unique) -> WebpageModalState? { state.getExternal(id) }
    func full(_ opened: [BrowserTabData], _ apps: Apps, _ body: @escaping ([BrowserTabData], [BrowserTabData], [BrowserTabData], [EnginePeer], [EnginePeer]) -> String) -> String {
        let sources = BrowserAppSources(recommended: { .single(apps.recommended?.map(personId)) }, recent: { .single(apps.recent.map(personId)) }, peers: { .single(apps.peers($0)) },
                                        allowsActivity: { .single { !apps.hidden.contains($0.id._internalGetInt64Value()) } })
        return wait(state.fullState(opened: .single(opened), sources: sources) |> take(1) |> map { body($0.opened, $0.state.recentlyUsed.map(\.tabdata), $0.recentlyMenu.map(\.tab), $0.recommended.map(\.peer), $0.recentUsedApps.map(\.peer)) })
    }
}

typealias NewTabs = BrowserTabList
typealias NewPermissions = WebAppPermissionsState
func updatePermissionsNew(_ postbox: Postbox, _ id: PeerId, _ f: @escaping (WebAppPermissionsState?) -> WebAppPermissionsState?) -> Signal<Never, NoError> {
    updateWebAppPermissionsStateInteractively(postbox: postbox, peerId: id, f)
}
