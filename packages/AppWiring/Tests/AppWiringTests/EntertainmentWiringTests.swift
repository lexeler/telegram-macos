import AppAnalytics
import AppWiring
import ChannelSettingsUI
import ChatCore
import ChatInputText
import ColorPalette
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramTheme
import XCTest
@testable import EntertainmentUI

final class EntertainmentWiringTests: XCTestCase {
    private let window = PortableWindow(size: CGSize(width: 900, height: 640))
    private lazy var navigation = LoomNavigationHost(LoomScreenHost(frame: CGRect(x: 0, y: 0, width: 520, height: 640)), window)
    private lazy var account = FakeAccount(window: window, loomUI: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) },
                                           bindings: AccountContextBindings(rootNavigation: { [unowned self] in navigation }))
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5))
    private var asked: [PeerId] = []
    private var flights: [(CGRect, MediaId)] = []

    override class func setUp() {
        super.setUp()
        setenv("XDG_CACHE_HOME", FileManager.default.temporaryDirectory.appendingPathComponent("wiring-" + UUID().uuidString).path, 1)
    }

    override func setUp() {
        super.setUp()
        navigation.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 520, height: 640))
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(size: CGSize(width: 1, height: 1)) }, icons: generateIcons(from:bubbled:), setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init()), animated: false)
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [window] in window }))
        EntertainmentUIHooks.install(entertainmentHooks { [unowned self] _, _, rect, _, mediaId in flights.append((rect, mediaId)) })
        installEntertainmentActions()
        AppActions.register(.entertainmentMakeChatInteraction) { [unowned self] context, peerId in
            asked.append(peerId)
            return FakeChat(peerId, context)
        }
    }

    override func tearDown() {
        EntertainmentUIHooks.install(EntertainmentUIHooks())
        AppActions.unregister(.entertainmentMakeChatInteraction)
        AppActions.unregister(.entertainmentMakeStickerImage)
        AppActions.unregister(.forumMakeTopicEmojiPicker)
        AppActions.unregister(.channelSettingsMakeReactionsEmojiPicker)
        super.tearDown()
    }

    private func file(_ id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
                                     immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 1, attributes: [], alternativeRepresentations: [])
    }

    private func sticker(_ id: Int64) -> StickerPackItem { StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: id), file: file(id), indexKeys: []) }

    private func panel(of controller: LoomScreenHost) throws -> EmojiesPanel {
        let session: EmojiesLoomSession = try XCTUnwrap((controller as? LoomScreenController)?.host())
        return session.panel
    }

    private func ids(_ panel: EmojiesPanel) -> [EmojiesSectionRowItem.SelectedItem.Source] { panel.selectedItems.map(\.source) }

    func testTheEmojiOfThePanelComeFromTheStore() {
        XCTAssertEqual(EntertainmentUIHooks.shared.emojiPanelCategories(), EmojiPanelStore.shared.panel().categories)
        XCTAssertEqual(EntertainmentUIHooks.shared.emojiPanelCategories().count, EmojiCategory.allCases.count)
    }

    func testTheAppLaunchesTheFlight() {
        let id = MediaId(namespace: 0, id: 3), rect = CGRect(x: 1, y: 2, width: 3, height: 4)
        EntertainmentUIHooks.shared.launchSendFlight(FakeChat(peerId, account), navigation.view, rect, nil, id)
        XCTAssertEqual(flights.map(\.0), [rect])
        XCTAssertEqual(flights.map(\.1), [id])
    }

    func testAChatOfAnotherKindGetsWhatIsPicked() {
        let hooks = EntertainmentUIHooks.shared, chat = FakeChat(peerId, account), context = Analytics.shared.unresolvedContext()
        hooks.appendPackEmojiWithContext?(chat, Updated_ChatTextInputState(string: "hello", attributes: []), context)
        XCTAssertEqual(chat.texts, ["hello"])
        hooks.sendPackStickerWithContext?(chat, file(4), true, true, context)
        hooks.sendCreatedStickerWithAnalytics?(chat, file(5), context, nil)
        XCTAssertEqual(chat.sent.map(\.file.fileId.id), [4, 5])
        XCTAssertEqual(chat.sent.map(\.silent), [true, false])
        XCTAssertEqual(chat.sent.map(\.scheduled), [true, false])
    }

    func testAChatSendsTheCreatedStickerItself() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wiring-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock {
            AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
            Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: folder) }
        }
        let context = FakeAccount(window: window, loomUI: account.loomUI, bindings: account.bindings, account: try OfflineAccount.open(at: folder.path, in: self).account)
        installEntertainmentActions()
        let chat = try XCTUnwrap(AppActions.perform(.entertainmentMakeChatInteraction, context, peerId) as? ChatInteraction)
        var sent: [Int64] = []
        chat.sendCreatedStickerWithAnalytics = { file, _, _ in sent.append(file.fileId.id) }
        EntertainmentUIHooks.shared.sendCreatedStickerWithAnalytics?(chat, file(5), Analytics.shared.unresolvedContext(), nil)
        XCTAssertEqual(chat.peerId, peerId)
        XCTAssertEqual(sent, [5])
    }

    func testAStickerIsMadeFromOnePicture() {
        let present = FeatureFilePanelsHooks.presentFilePanel
        defer { FeatureFilePanelsHooks.presentFilePanel = present }
        var asked: [(extensions: [String]?, several: Bool)] = []
        FeatureFilePanelsHooks.presentFilePanel = { extensions, several, _, _, _, _, _, _ in asked.append((extensions, several)) }
        AppActions.perform(.entertainmentMakeStickerImage, account, (window, Analytics.shared.unresolvedContext(), nil, nil, { _ in }))
        XCTAssertEqual(asked.map(\.extensions), [["png", "jpg", "jpeg", "tiff", "heic", "webp"]])
        XCTAssertEqual(asked.map(\.several), [false])
    }

    func testTheForumPickerHasTheWidthOfTheNavigationAndHandsOverWhatIsPicked() throws {
        var picked: [(Int64, CGRect?)] = []
        let picker = try XCTUnwrap(AppActions.perform(.forumMakeTopicEmojiPicker, account, (peerId, { picked.append(($0.file.fileId.id, $1)) })) ?? nil)
        let panel = try panel(of: picker.controller), rect = CGRect(x: 1, y: 2, width: 3, height: 4)

        XCTAssertEqual(asked, [peerId])
        XCTAssertEqual(panel.peerId, peerId)
        XCTAssertEqual(picker.controller.view.frame.width, 480)
        panel.interactions?.sendAnimatedEmoji(sticker(7), nil, nil, nil, rect)
        XCTAssertEqual(picked.map(\.0), [7])
        XCTAssertEqual(picked.first?.1, rect)

        picker.selectEmoji(9)
        XCTAssertEqual(ids(panel), [.custom(9)])
        picker.selectLetter("News", 0x6FB9F0)
        XCTAssertEqual(panel.externalTopic?.title, "News")
        XCTAssertEqual(panel.externalTopic?.iconColor, 0x6FB9F0)
        XCTAssertTrue(panel.selectedItems.isEmpty)
    }

    func testTheReactionsPickerStartsWithTheChosenOnesAndFollowsThem() throws {
        var picked: [Int64] = []
        let picker = try XCTUnwrap(AppActions.perform(.channelSettingsMakeReactionsEmojiPicker, account, (peerId, [1, 2], { picked.append($0.file.fileId.id) })) ?? nil)
        let panel = try panel(of: picker.controller)

        XCTAssertEqual(asked, [peerId])
        XCTAssertEqual(panel.peerId, peerId)
        XCTAssertEqual(ids(panel), [.custom(1), .custom(2)])
        panel.interactions?.sendAnimatedEmoji(sticker(7), nil, nil, nil, nil)
        XCTAssertEqual(picked, [7])
        picker.setSelectedIds([2, 3])
        XCTAssertEqual(ids(panel), [.custom(2), .custom(3)])
    }

    func testWithoutAChatThereIsNoPicker() {
        AppActions.unregister(.entertainmentMakeChatInteraction)
        XCTAssertNil(AppActions.perform(.forumMakeTopicEmojiPicker, account, (peerId, { _, _ in })) ?? nil)
        XCTAssertNil(AppActions.perform(.channelSettingsMakeReactionsEmojiPicker, account, (peerId, [], { _ in })) ?? nil)
    }
}
