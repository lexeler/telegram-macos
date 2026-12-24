import Foundation
import IdentifiedEquatable
import LoomCore
import Postbox
import Shared
import SwiftSignalKit
import TelegramCore
import PlatformServices

enum Stand { static var secrets: PlatformSecrets = UnavailableSecrets() }

extension LoomPixelImage: @retroactive Equatable {
    public static func == (lhs: LoomPixelImage, rhs: LoomPixelImage) -> Bool { lhs === rhs }
}
extension RequestWebViewResult: @retroactive Equatable {
    public static func == (lhs: RequestWebViewResult, rhs: RequestWebViewResult) -> Bool { lhs.queryId == rhs.queryId && lhs.flags == rhs.flags && lhs.url == rhs.url }
}
extension Peer {
    var botInfo: BotUserInfo? { (self as? TelegramUser)?.botInfo }
    var displayTitle: String { (self as? TelegramUser)?.firstName ?? "" }
}

public final class Account {
    let id: Int64
    let uuid: String
    let peerId: PeerId
    private let database: Postbox?
    var postbox: Postbox { database! }
    init(id: Int64, uuid: String, postbox: Postbox?) { self.id = id; self.uuid = uuid; peerId = personId(id); database = postbox }
}
public struct AppConfiguration { func getStringValue(_ name: String, orElse: String) -> String { "age" } }
public final class SharedContext {
    var active: [Account] = []
    var activeAccounts: Signal<(primary: Int?, accounts: [(Int64, Account)], current: Int?), NoError> { .single((nil, active.map { ($0.id, $0) }, nil)) }
}
public protocol AccountContextProtocol: AnyObject {
    var account: Account { get }
    var sharedContext: SharedContext { get }
    var appConfiguration: AppConfiguration { get }
    var engine: TelegramEngine { get }
}
final class Context: AccountContextProtocol {
    let account: Account
    let sharedContext: SharedContext
    let appConfiguration = AppConfiguration()
    let engine: TelegramEngine
    init(account: Account, shared: SharedContext) { self.account = account; sharedContext = shared; engine = TelegramEngine(account: account) }
}
struct EngineDataMap { let ids: [PeerId]; init(_ items: [TelegramEngine.EngineData.Item.Peer.Peer]) { ids = items.map(\.id) } }
public final class TelegramEngine {
    enum EngineData { enum Item {
        enum Peer { struct Peer { let id: PeerId } }
        enum ItemCache { struct Item { let collectionId: Int8; let id: EngineDataBuffer } }
    } }
    struct Peers {
        let account: Account
        let apps: () -> Apps?
        func secureBotStorageUuid() -> Signal<String, NoError> { .single(account.uuid) }
        func recommendedAppPeerIds() -> Signal<[PeerId]?, NoError> { .single(apps()!.recommended?.map(personId)) }
        func recentApps() -> Signal<[PeerId], NoError> { .single(apps()!.recent.map(personId)) }
    }
    struct DataSource {
        let apps: () -> Apps?
        func get(_ item: EngineData.Item.Peer.Peer) -> Signal<EnginePeer?, NoError> { .single(bots.first { $0.id == item.id }) }
        func subscribe(_ map: EngineDataMap) -> Signal<[PeerId: Any], NoError> { .single(apps()!.peers(map.ids)) }
        func subscribe(_ item: EngineData.Item.ItemCache.Item) -> Signal<CodableEntry?, NoError> { .never() }
    }
    var apps: Apps?
    let account: Account
    init(account: Account) { self.account = account }
    var peers: Peers { Peers(account: account) { [unowned self] in apps } }
    var data: DataSource { DataSource { [unowned self] in apps } }
}
struct Visibility { let hidden: Set<Int64>; func allowsActivity(from id: PeerId) -> Bool { !hidden.contains(id.id._internalGetInt64Value()) } }
enum FeatureHiddenChatsHooks {
    static var hidden: Set<Int64> = []
    struct Source { let visibility: Signal<Visibility, NoError> }
    static func context(for account: Account) -> Source { Source(visibility: .single(Visibility(hidden: hidden))) }
}

struct OldStorage {
    let secrets: RecordingSecrets
    let uuids: [String]
    func context(_ index: Int, _ active: [Int]) -> Context {
        Stand.secrets = secrets
        let shared = SharedContext()
        shared.active = active.map { Account(id: Int64($0 + 1), uuid: uuids[$0], postbox: nil) }
        return Context(account: Account(id: Int64(index + 1), uuid: uuids[index], postbox: nil), shared: shared)
    }
    func set(_ i: Int, _ a: [Int], _ bot: PeerId, _ key: String, _ value: String?) -> String { wait(WebAppSecureStorage.setValue(context: context(i, a), botId: bot, key: key, value: value)) }
    func get(_ i: Int, _ a: [Int], _ bot: PeerId, _ key: String) -> String { wait(WebAppSecureStorage.getValue(context: context(i, a), botId: bot, key: key)) }
    func check(_ i: Int, _ a: [Int], _ bot: PeerId, _ key: String) -> String { wait(WebAppSecureStorage.checkRestoreAvailability(context: context(i, a), botId: bot, key: key) |> map { $0.map { "\($0.uuid) \($0.accountName)" }.joined(separator: ",") }) }
    func transfer(_ i: Int, _ a: [Int], _ bot: PeerId, _ from: String) -> String { wait(WebAppSecureStorage.transferAllValues(context: context(i, a), fromUuid: from, botId: bot)) }
    func clear(_ i: Int, _ a: [Int], _ bot: PeerId) -> String { wait(WebAppSecureStorage.clearStorage(context: context(i, a), botId: bot)) }
}

final class OldRecents {
    private let context = Context(account: Account(id: 1, uuid: "1", postbox: nil), shared: SharedContext())
    private lazy var state = BrowserStateContext(context: context)
    func add(_ tab: BrowserTabData) { state.add(WebappRecentlyUsed(tabdata: tab)) }
    func setExternal(_ id: BrowserTabData.Unique, _ external: WebpageModalState) { state.setExternalState(id, external: external) }
    func external(_ id: BrowserTabData.Unique) -> WebpageModalState? { state.getExternal(id) }
    func full(_ opened: [BrowserTabData], _ apps: Apps, _ body: @escaping ([BrowserTabData], [BrowserTabData], [BrowserTabData], [EnginePeer], [EnginePeer]) -> String) -> String {
        (context.engine.apps, FeatureHiddenChatsHooks.hidden) = (apps, apps.hidden)
        state.browserState.set(.single(opened))
        return wait(state.fullState() |> take(1) |> map { body($0.opened, $0.state.recentlyUsed.map(\.tabdata), $0.recentlyMenu.map(\.tab), $0.recommended.map(\.peer), $0.recentUsedApps.map(\.peer)) })
    }
}

typealias OldTabs = Snapshot
typealias OldPermissions = WebAppPermissionsState
func updatePermissionsOld(_ postbox: Postbox, _ id: PeerId, _ f: @escaping (WebAppPermissionsState?) -> WebAppPermissionsState?) -> Signal<Never, NoError> {
    updateWebAppPermissionsStateInteractively(context: Context(account: Account(id: 1, uuid: "1", postbox: postbox), shared: SharedContext()), peerId: id, f)
}
