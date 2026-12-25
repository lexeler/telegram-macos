import ChatInputText
import ChatModeTypes
import BuildConfig
import ColorPalette
import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

final class FakeShared: SharedAccountContextProtocol {
    var accountManager: AccountManager<TelegramAccountManagerTypes> { fatalError() }; var callStatusBarMenuItems: (() -> [ContextMenuItem])?
    var appEncryptionValue: AppEncryptionParameters { fatalError() }; var hasActiveCall: Bool { false }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { .single((nil, [], nil)) }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { .single((nil, [])) }
    var baseSettings: BaseApplicationSettings { .defaultSettings }; var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { .single(.defaultSettings) }
    func isLite(_ key: LiteModeKey) -> Bool { false }; func beginNewAuth(testingEnvironment: Bool) {}; func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {}
    func endCurrentCall() -> Signal<Bool, NoError> { .single(true) }; func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(true) }; func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) {}
}

final class FakeAccount: AccountContextProtocol, LoomUIContextProviding {
    let hostWindow: PlatformWindow, loomUI: LoomUIEnvironment, bindings: AccountContextBindings
    private let opened: Account?
    private(set) lazy var engine = TelegramEngine(account: account)
    init(window: PlatformWindow, loomUI: LoomUIEnvironment, bindings: AccountContextBindings, account: Account? = nil) { (hostWindow, self.loomUI, self.bindings, opened) = (window, loomUI, bindings, account) }
    let sharedContext = FakeShared(); let cancelGlobalSearch = ValuePromise<Bool>(false, ignoreRepeated: true); let globalPeerHandler = Promise<ChatLocation?>(nil); let globalForumId = ValuePromise<PeerId?>(nil, ignoreRepeated: true)
    var account: Account { opened! }
    var peerId: PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)) }; var myPeer: Peer? { nil }; var isPremium: Bool { false }; var isSupport: Bool { false }; var isExternal: Bool { true }; var isCurrent: Bool { true }; var isFrozen: Bool { false }; var debug: Bool { false }
    var timeDifference: TimeInterval { 0 }; var timestamp: Int32 { 0 }; var tonBalance: Int64 { 0 }; var isInGlobalSearch = false; var appConfiguration: AppConfiguration = .defaultValue; var limitConfiguration: LimitsConfiguration { .defaultValue }; var peerNameColors: PeerNameColors { .defaultValue }
    var meUrlPrefix: String { "https://t.me/" }; var meUrlDisplayPrefix: String { "t.me/" }; var meUrlHost: String { "t.me" }; var layout: SplitViewState { .dual }; var layoutValue: Signal<SplitViewState, NoError> { .single(.dual) }
    var contentSettings: ContentSettings { .default }; var contentConfig: ContentSettingsConfiguration = .default; var recentlyUserPeerIds: Signal<[PeerId], NoError> { .single([]) }; var privacy: Signal<AccountPrivacySettings?, NoError> { .single(nil) }
    var isKeyWindow: Signal<Bool, NoError> { .single(true) }; var starsGiveawayOptions: Signal<[StarsTopUpOption], NoError> { .single([]) }; var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { fatalError() }
    var premiumLimits: PremiumLimitConfig { PremiumLimitConfig(appConfiguration: .defaultValue) }; var premiumOrder: PremiumPromoOrder { fatalError() }; var globalLocationId: ChatLocation?; var autoplayMedia: AutoplayMediaPreferences { .defaultSettings }
    var stickerSettings: StickerSettings { .defaultSettings }; var emojiGameInfo: EmojiGameInfo { fatalError() }; var audioTranscriptionTrial: AudioTranscription.TrialState { .defaultValue }; var giftAuctionsManager: GiftAuctionsManager { fatalError() }
    var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { ([], (0, 0)) }; var temporaryPassword: String? { nil }; var premiumIsBlocked: Bool { false }
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }; var starsContext: StarsContext { fatalError() }; var tonContext: StarsContext { fatalError() }; var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }
    var activeSessionsContext: ActiveSessionsContext { fatalError() }; var blockedPeersContext: BlockedPeersContext { fatalError() }; var webSessions: WebSessionsContext { fatalError() }
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput { fatalError() }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { .single(nil) }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { .single(0) }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) {}
    func addRecentlyUsedPeer(peerId: PeerId) {}; func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {}
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }; func isLite(_ key: LiteModeKey) -> Bool { false }
}

final class FakeChat: ChatInteractionProtocol {
    let peerId: PeerId, interactionContext: any AccountContextProtocol
    init(_ peerId: PeerId, _ context: any AccountContextProtocol) { (self.peerId, interactionContext) = (peerId, context) }
    private(set) var sent: [(file: TelegramMediaFile, silent: Bool, scheduled: Bool)] = []
    private(set) var texts: [String] = []
    var peer: Peer? { nil }
    var activitySpace: PeerActivitySpace { PeerActivitySpace(peerId: peerId, category: .global) }
    var presentationPeer: Peer? { nil }
    var presentationCachedData: (any CachedPeerData)? { nil }
    var presentationSlowMode: SlowMode? { nil }
    var presentationSendPaidMessageStars: StarsAmount? { nil }
    var presentationIsNormalState: Bool { true }
    var appendAttributedText: (Updated_ChatTextInputState) -> Void { { _ in } }
    var showEmojiUseTooltip: () -> Void { {} }
    func sendFile(_ file: TelegramMediaFile, silent: Bool, query: String?, scheduled: Bool, collectionId: ItemCollectionId?) { sent.append((file, silent, scheduled)) }
    func appendText(_ text: Updated_ChatTextInputState, selectedRange: Range<Int>?) -> Range<Int> {
        texts.append(text.string)
        return 0 ..< 0
    }
    func setIsEmojiSection(_ value: Bool) {}
    var stickerPresentationUpdates: Signal<ChatStickerPresentation, NoError> { .complete() }
}
