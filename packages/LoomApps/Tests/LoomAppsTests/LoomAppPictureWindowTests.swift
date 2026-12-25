@testable import LoomAppsBridge
@testable import LoomAppsCore
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class LoomAppPictureWindowTests: XCTestCase {
    private final class Event: LoomInputEvent {
        let eventKind: LoomEventKind
        let eventWindow: LoomHostWindow?
        let locationInWindow: CGPoint
        let eventModifiers: LoomModifierFlags
        let keyCode: UInt16
        let characters: String?
        let scrollingDeltaX: CGFloat, scrollingDeltaY: CGFloat
        let clickCount: Int
        let eventPhase: LoomEventPhase = [], eventMomentum: LoomEventPhase = []
        let rawScrollDelta = (x: 0.0, y: 0.0, count: 0)
        let timestamp = 0.0
        let eventNumber = 0
        let deltaX: CGFloat = 0, deltaY: CGFloat = 0, magnification: CGFloat = 0
        let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = false, isARepeat = false
        let rotation: Float = 0
        var charactersIgnoringModifiers: String? { characters }

        init(_ kind: LoomEventKind, in window: LoomHostWindow?, at point: CGPoint = CGPoint(x: 10, y: 20), modifiers: LoomModifierFlags = [], keyCode: UInt16 = 0,
             characters: String? = nil, scroll: CGPoint = .zero, clicks: Int = 1) {
            (eventKind, eventWindow, locationInWindow, eventModifiers, self.keyCode, self.characters) = (kind, window, point, modifiers, keyCode, characters)
            (scrollingDeltaX, scrollingDeltaY, clickCount) = (scroll.x, scroll.y, clicks)
        }
    }

    private var window: LoomViewWindow!
    private var presenter: LoomAppPictureWindow!
    private var inputs: [LoomAppInput] = []
    private var sizes: [[Int]] = []

    override func setUpWithError() throws {
        window = LoomViewWindow(size: CGSize(width: 10, height: 10))
        let manifest = try LoomAppManifest(id: "shown", title: "Shown", width: 300, height: 200)
        presenter = LoomAppPictureWindow(window: window, request: LoomAppWindowRequest(manifest: manifest, dark: false))
        presenter.onInput = { self.inputs.append($0) }
        presenter.onResize = { self.sizes.append([$0, $1, $2]) }
    }

    override func tearDown() {
        presenter.close()
        presenter = nil
        window = nil
        super.tearDown()
    }

    func testTheWindowHasTheTitleAndTheSizeOfTheManifest() {
        XCTAssertEqual(window.title, "Shown")
        XCTAssertEqual(window.root.bounds.size, CGSize(width: 300, height: 200))
        XCTAssertEqual(presenter.scale, 1)
    }

    func testAPictureIsShown() throws {
        let spec = try XCTUnwrap(LoomAppWindowSpec(epoch: 1, width: 240, height: 160, scale: 2))
        presenter.show(LoomAppPicture(spec: spec, pixels: Data(repeating: 0x40, count: spec.pixelBytes)))
        let image = try XCTUnwrap(presenter.shownImage)
        XCTAssertEqual([image.width, image.height], [480, 320])
        XCTAssertEqual(image.pixels[0], 0x40)
    }

    func testAResizeIsReportedOnceInWholePoints() {
        window.root.frame.size = CGSize(width: 400.4, height: 300)
        presenter.sizeChanged()
        presenter.sizeChanged()
        window.root.frame.size = CGSize(width: 400.2, height: 300)
        presenter.sizeChanged()
        XCTAssertEqual(sizes, [[400, 300, 1]])
        window.backingScaleFactor = 2
        presenter.sizeChanged()
        XCTAssertEqual(sizes.last, [400, 300, 2])
        XCTAssertEqual(presenter.scale, 2)
        window.backingScaleFactor = 3
        XCTAssertEqual(presenter.scale, 2)
    }

    func testThePointerWheelAndKeysOfTheWindowGoToTheApp() throws {
        XCTAssertTrue(presenter.consume(Event(.primaryDown, in: window, clicks: 2)))
        XCTAssertTrue(presenter.consume(Event(.primaryUp, in: window, modifiers: [.shift, .command])))
        XCTAssertTrue(presenter.consume(Event(.secondaryDown, in: window)))
        XCTAssertTrue(presenter.consume(Event(.moved, in: window)))
        XCTAssertTrue(presenter.consume(Event(.exited, in: window)))
        XCTAssertTrue(presenter.consume(Event(.scroll, in: window, scroll: CGPoint(x: 1, y: -5))))
        XCTAssertEqual(inputs.map(\.kind), [.down, .up, .down, .move, .leave, .wheel])
        XCTAssertEqual([inputs[0].x, inputs[0].y, Double(inputs[0].clicks)], [10, 20, 2])
        XCTAssertEqual(inputs[1].modifiers, 9)
        XCTAssertEqual(inputs[2].button, 1)
        XCTAssertEqual([inputs[5].dx, inputs[5].dy], [1, -5])
        for input in inputs { XCTAssertNotNil(LoomAppInput(input.frame, windowWidth: 400, windowHeight: 300), input.kind.rawValue) }
    }

    func testEventsOfOtherWindowsStayWithTheirOwners() {
        let other = LoomViewWindow(size: CGSize(width: 10, height: 10))
        XCTAssertFalse(presenter.consume(Event(.primaryDown, in: other)))
        XCTAssertFalse(presenter.consume(Event(.primaryDown, in: nil)))
        XCTAssertTrue(inputs.isEmpty)
        window.isKeyWindow = false
        XCTAssertFalse(presenter.consume(Event(.keyDown, in: nil, keyCode: 0, characters: "a")))
        window.isKeyWindow = true
        XCTAssertTrue(presenter.consume(Event(.keyDown, in: nil, keyCode: 0, characters: "a")))
    }

    func testTypedCharactersGoAsTextAndOtherKeysByName() throws {
        XCTAssertTrue(presenter.consume(Event(.keyDown, in: nil, keyCode: 0, characters: "a")))
        XCTAssertTrue(presenter.consume(Event(.keyDown, in: nil, keyCode: 0, characters: "ж")))
        XCTAssertTrue(presenter.consume(Event(.keyDown, in: nil, keyCode: 36, characters: "\r")))
        XCTAssertTrue(presenter.consume(Event(.keyDown, in: nil, keyCode: 123, characters: "\u{F702}")))
        XCTAssertTrue(presenter.consume(Event(.keyDown, in: nil, modifiers: .command, keyCode: 0, characters: "a")))
        XCTAssertTrue(presenter.consume(Event(.keyUp, in: nil, keyCode: 36)))
        XCTAssertFalse(presenter.consume(Event(.keyDown, in: nil, keyCode: 999, characters: nil)))
        XCTAssertEqual(inputs.map(\.kind), [.text, .text, .key, .key, .key, .keyUp])
        XCTAssertEqual(inputs.map { $0.kind == .text ? $0.text : $0.key }, ["a", "ж", "enter", "left", "a", "enter"])
        XCTAssertEqual(inputs[4].modifiers, 8)
    }

    func testClosingTheWindowIsReportedAndStopsTheInput() {
        var closed = 0
        presenter.onClose = { closed += 1 }
        presenter.userClosed()
        XCTAssertEqual(closed, 1)
        presenter.close()
        XCTAssertFalse(presenter.consume(Event(.primaryDown, in: window)))
        XCTAssertTrue(inputs.isEmpty)
    }
}
