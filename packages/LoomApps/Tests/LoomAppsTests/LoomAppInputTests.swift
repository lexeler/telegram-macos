@testable import LoomAppsCore
import LoomCore
import XCTest

final class LoomAppInputTests: XCTestCase {
    private func decode(_ frame: LoomAppFrame) -> LoomAppInput? { LoomAppInput(frame, windowWidth: 360, windowHeight: 520) }

    func testEveryKindSurvivesTheWire() throws {
        var press = LoomAppInput(.down)
        (press.x, press.y, press.button, press.clicks, press.modifiers) = (10.5, 20, 1, 2, 9)
        var wheel = LoomAppInput(.wheel)
        (wheel.x, wheel.y, wheel.dx, wheel.dy, wheel.precise) = (1, 2, -3, 40, true)
        var key = LoomAppInput(.key)
        (key.key, key.modifiers) = ("enter", 2)
        var text = LoomAppInput(.text)
        text.text = "héllo"
        var move = LoomAppInput(.move)
        (move.x, move.y) = (360, 520)
        var up = LoomAppInput(.up)
        (up.x, up.y) = (0, 0)
        var keyUp = LoomAppInput(.keyUp)
        keyUp.key = "a"
        var leave = LoomAppInput(.leave)
        (leave.x, leave.y) = (5, 5)
        for input in [press, wheel, key, text, move, up, keyUp, leave] {
            var reader = LoomAppFrameReader()
            let frame = try XCTUnwrap(reader.append(try XCTUnwrap(LoomAppWire.encode(input.frame))).first)
            XCTAssertEqual(decode(frame), input, input.kind.rawValue)
        }
    }

    func testPositionsOutsideTheWindowOrNotFiniteAreRefused() {
        for (x, y) in [(-1.0, 0.0), (0.0, -0.5), (361.0, 0.0), (0.0, 521.0), (.nan, 0.0), (.infinity, 0.0), (0.0, -.infinity)] {
            var input = LoomAppInput(.move)
            (input.x, input.y) = (x, y)
            XCTAssertNil(decode(input.frame), "\(x) \(y)")
        }
    }

    func testButtonsClicksAndModifiersAreChecked() {
        for (button, clicks, mods) in [(3, 1, 0), (-1, 1, 0), (0, 0, 0), (0, 4, 0), (0, 1, 16), (0, 1, -1)] {
            var input = LoomAppInput(.down)
            (input.button, input.clicks, input.modifiers) = (button, clicks, mods)
            XCTAssertNil(decode(input.frame), "\(button) \(clicks) \(mods)")
        }
    }

    func testAWheelThatIsHugeOrNotANumberIsRefused() {
        for (dx, dy) in [(0.0, 10_001.0), (-10_001.0, 0.0), (.nan, 0.0), (0.0, .infinity)] {
            var input = LoomAppInput(.wheel)
            (input.dx, input.dy) = (dx, dy)
            XCTAssertNil(decode(input.frame), "\(dx) \(dy)")
        }
    }

    func testOnlyKnownKeysPass() {
        for name in ["", "Enter", "f13", "enter ", String(repeating: "a", count: 40)] {
            var input = LoomAppInput(.key)
            input.key = name
            XCTAssertNil(decode(input.frame), name)
        }
    }

    func testTextIsShortAndHasNoControlCharacters() {
        for text in ["", String(repeating: "x", count: 65), "a\nb", "a\u{7}", "\u{0}"] {
            var input = LoomAppInput(.text)
            input.text = text
            XCTAssertNil(decode(input.frame), text.debugDescription)
        }
        var longest = LoomAppInput(.text)
        longest.text = String(repeating: "я", count: 64)
        XCTAssertEqual(decode(longest.frame), longest)
    }

    func testOtherFramesAndWrongTypesAreRefused() {
        XCTAssertNil(decode(LoomAppFrame(.log)))
        XCTAssertNil(decode(LoomAppFrame(.input, ["kind": .string("drag")])))
        XCTAssertNil(decode(LoomAppFrame(.input, ["kind": .string("move"), "x": .string("1"), "y": .double(1), "mods": .int(0)])))
        XCTAssertNil(decode(LoomAppFrame(.input, ["kind": .int(1)])))
    }
}
