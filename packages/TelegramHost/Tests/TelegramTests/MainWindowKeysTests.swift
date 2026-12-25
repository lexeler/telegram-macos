import AppWiring
import InAppSettings
import LoomCore
import LoomSignalBridge
import PlatformServices
import SettingsUI
import Strings
@testable import TelegramStart
import XCTest

final class MainWindowKeysTests: XCTestCase {
    private final class Press: LoomInputEvent {
        var eventKind = LoomEventKind.keyDown
        weak var eventWindow: LoomHostWindow?
        var eventPhase: LoomEventPhase = []
        var eventMomentum: LoomEventPhase = []
        var eventModifiers: LoomModifierFlags = []
        var rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
        var timestamp: TimeInterval = 0
        var locationInWindow = CGPoint.zero
        var eventNumber = 0, clickCount = 0
        var deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
        var hasPreciseScrollingDeltas = false, isDirectionInvertedFromDevice = false
        var magnification: CGFloat = 0, rotation: Float = 0
        var keyCode: UInt16 = 0
        var isARepeat = false
        var characters: String?, charactersIgnoringModifiers: String?
    }

    private let shortcuts = Shortcuts()
    private var window: PortableWindow!
    private var done: [String] = []
    private let usual = PortableWindow.commands

    override func setUpWithError() throws {
        var stored: Data?
        shortcuts.install(store: Shortcuts.Store(load: { stored }, save: { stored = $0 }))
        shortcuts.catalogProvider = { KeyboardShortcutsCatalog.load() }
        PortableWindow.commands = { [shortcuts] in KeyboardShortcut(event: $0).map(shortcuts.commands) ?? [] }
        var keys = MainWindowKeys()
        keys.quickSwitcher = { [unowned self] _ in done.append("quick"); return .invoked }
        keys.globalSearch = { [unowned self] _ in done.append("search") }
        keys.accounts = { [unowned self] in done.append("accounts") }
        keys.savedMessages = { [unowned self] in done.append("saved") }
        keys.chats = { [unowned self] in done.append("chats") }
        keys.calls = { [unowned self] in done.append("calls") }
        keys.settings = { [unowned self] in done.append("settings") }
        keys.shortcuts = { [unowned self] in done.append("shortcuts") }
        keys.chat = { [unowned self] in done.append("chat \($0) \($1)") }
        window = PortableWindow(size: CGSize(width: 400, height: 300))
        keys.install(in: window, owner: window)
        window.makeKeyAndOrderFront(nil)
    }

    override func tearDown() { PortableWindow.commands = usual }

    private func press(_ key: KeyboardKey, _ modifiers: LoomModifierFlags = .command) -> [String] {
        let press = Press()
        (press.keyCode, press.eventModifiers) = (key.rawValue, modifiers)
        done = []
        _ = window.send(press)
        return done
    }

    func testTheKeysOfTheMacOpenSearchAndAccounts() {
        XCTAssertEqual(press(.K), ["quick"])
        XCTAssertEqual(press(.F, [.command, .shift]), ["search"])
        XCTAssertEqual(press(.M, [.command, .shift]), ["accounts"])
        XCTAssertEqual([press(.K, []), press(.F, .command), press(.M, [.command, .option])], [[], [], []])
    }

    func testTheNumbersChooseAFolderOrAChatAndOptionAlwaysAChat() {
        let digits: [KeyboardKey] = [.One, .Two, .Three, .Four, .Five, .Six, .Seven, .Eight, .Nine]
        for (index, key) in digits.enumerated() {
            XCTAssertEqual(press(key), ["chat \(index) false"])
            XCTAssertEqual(press(key, [.command, .option]), ["chat \(index) true"])
        }
        XCTAssertEqual(press(.Minus, [.command, .option]), ["chat 9 true"])
        XCTAssertEqual([press(.Three, []), press(.Three, [.command, .shift]), press(.Minus), press(.Minus, [.option])], [[], [], [], []])
    }

    func testControlSlashOpensTheShortcuts() {
        XCTAssertEqual(press(.Slash), ["shortcuts"])
        XCTAssertEqual([press(.Slash, []), press(.Slash, [.command, .shift])], [[], []])
    }

    func testTheCommandsAnswerTheKeysThatAPersonGivesThem() {
        XCTAssertEqual(press(.S, [.command, .option]), [])
        shortcuts.replaceSettings(ShortcutSettings(custom: ["open_saved_messages": "opt+cmd+S", "show_chats": "opt+cmd+G", "show_calls": "opt+cmd+C", "show_settings": "opt+cmd+P"]))
        XCTAssertEqual([KeyboardKey.S, .G, .C, .P].flatMap { press($0, [.command, .option]) }, ["saved", "chats", "calls", "settings"])
    }

    func testAChangedKeyWorksAtOnceAndTheOldOneDoesNot() {
        shortcuts.replaceSettings(ShortcutSettings(overrides: ["quick_search": "opt+cmd+J", "global_search": "cmd+E", "switch_account": "opt+cmd+L"]))
        XCTAssertEqual([press(.J, [.command, .option]), press(.E), press(.L, [.command, .option])], [["quick"], ["search"], ["accounts"]])
        XCTAssertEqual([press(.K), press(.F, [.command, .shift]), press(.M, [.command, .shift])], [[], [], []])
    }
}
