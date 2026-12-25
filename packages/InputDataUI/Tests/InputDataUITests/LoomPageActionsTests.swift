import LoomCompiler
import LoomTelegram
import SwiftSignalKit
import XCTest
@testable import InputDataUI

final class LoomPageActionsTests: XCTestCase {
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    private let libraries: LoomLibraries = {
        let libraries = LoomTelegramLibraries.registry()
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { _ in nil }, menu: { _ in (LoomUIContext(theme: .light, localize: { $0 }), nil) }))
        return libraries
    }()

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-page-actions-\(UUID().uuidString)")

    override class func setUp() { UITestBootstrap.install() }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func screen(_ source: String = "import navigate\non done() { navigate.back() }\nScreen { Text(\"Page\") }") throws -> LoomScreenController {
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries)
        let bundle = try LoomTestFixtures.bundle(at: folder.appendingPathComponent("\(UUID().uuidString).bundle"), id: "test.page", binary: document.encoded())
        let screen = try LoomScreenController(.bundled(id: "test.page", bundle: bundle), environment: environment)
        screen.libraries = libraries
        return screen
    }

    private func push(_ page: LoomScreenController, over first: LoomScreenController, in window: Window) -> LoomNavigationHost {
        let navigation = LoomNavigationHost(first, window)
        window.rootController = navigation
        navigation.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 800, height: 600))
        navigation.push(page, false)
        return navigation
    }

    private func wait(until done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    func testBackLeavesAPushedPage() throws {
        let window = UITestBootstrap.window(800, 600)
        defer { window.close() }
        let first = try screen(), page = try screen()
        let navigation = push(page, over: first, in: window)
        XCTAssertTrue(navigation.controller === page)

        page.handle("done")

        XCTAssertTrue(navigation.controller === first)
    }

    func testAPageWithItsOwnBackHandlerIsLeftWithBack() throws {
        let window = UITestBootstrap.window(800, 600)
        defer { window.close() }
        let first = try screen(), page = try screen("import navigate\nstate saved = false\non back() { saved = true\nnavigate.back() }\nScreen { Text(\"Page\") }")
        let navigation = push(page, over: first, in: window)
        XCTAssertTrue(navigation.controller === page)

        navigation.back()
        wait { navigation.controller === first }

        XCTAssertEqual(page.slotValue("saved"), true)
        XCTAssertTrue(navigation.controller === first)
    }

    func testBackClosesACard() throws {
        let window = UITestBootstrap.window(800, 600)
        defer { LoomModals.closeAll(in: window); window.close() }
        let card = LoomScreenModal(try screen())
        XCTAssertTrue(LoomScreens.present(card, for: window, style: .overlay.animated(false)))
        let modal = try XCTUnwrap(card.modal)

        card.screen.handle("done")

        XCTAssertTrue(modal.isClosing)
    }

    func testBackInAPageOfACardShowsTheCardAgain() throws {
        let window = UITestBootstrap.window(800, 600)
        defer { LoomModals.closeAll(in: window); window.close() }
        let card = LoomScreenModal(try screen()), page = try screen()
        XCTAssertTrue(LoomScreens.present(card, for: window, style: .overlay.animated(false)))
        let modal = try XCTUnwrap(card.modal)
        XCTAssertTrue(card.screen.pushPage(page, event: ""))
        wait { card.currentPage === page }
        XCTAssertTrue(card.currentPage === page)

        page.handle("done")

        XCTAssertTrue(card.currentPage === card.screen)
        XCTAssertFalse(modal.isClosing)
    }

    func testASecretIsCheckedByTheCodeOfItsScreen() throws {
        let check = "import ui\nstate answer = \"\"\non check() { try { await ui.checkSecret(\"field\")\nanswer = \"right\" } catch err { answer = err.kind ?? err } }\nScreen { Text(answer) }"
        for (result, answer) in [(Signal<Never, String>.complete(), "right"), (.fail("wrong"), "wrong"), (.fail(""), "generic")] {
            let page = try screen(check)
            page.checkSecret { _ in result }
            _ = page.view
            page.handle("check")
            wait { page.slotValue("answer")?.asString != "" }
            XCTAssertEqual(page.slotValue("answer"), .string(answer))
        }
    }

    func testASecretWithoutACheckIsRefused() throws {
        let page = try screen("import ui\nstate answer = \"\"\non check() { try { await ui.checkSecret(\"field\")\nanswer = \"right\" } catch err { answer = err } }\nScreen { Text(answer) }")
        _ = page.view
        page.handle("check")
        wait { page.slotValue("answer")?.asString != "" }
        XCTAssertEqual(page.slotValue("answer"), "unsupported")
    }
}
