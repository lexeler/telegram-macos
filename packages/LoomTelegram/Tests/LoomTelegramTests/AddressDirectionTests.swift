import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class AddressDirectionTests: XCTestCase {
    private func root(_ source: String, rightToLeft: Bool) throws -> LoomRuntime {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("ZStack(alignment: .topLeading) { \(source) }", prelude: LoomPrelude.telegram))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.rightToLeft = rightToLeft
        engine.layout(runtime.root, in: CGSize(width: 400, height: 400))
        XCTAssertEqual(runtime.root.rightToLeft, rightToLeft)
        return runtime
    }

    private func texts(_ element: Element) -> [String] {
        var found = element.kind == .text ? [element.style.text] : []
        for child in element.children { found += texts(child) }
        return found
    }

    private func rows(_ source: String, rightToLeft: Bool) throws -> [[String]] {
        let runtime = try root(source, rightToLeft: rightToLeft)
        var rows: [[String]] = []
        func visit(_ element: Element) {
            if element.kind == .hstack, element.children.count > 1 {
                rows.append(element.children.sorted { $0.frame.minX < $1.frame.minX }.flatMap(texts))
            } else {
                element.children.forEach(visit)
            }
        }
        visit(runtime.root)
        return rows
    }

    func testAnAddressInATransactionReadsFromLeftToRight() throws {
        for rightToLeft in [false, true] {
            XCTAssertEqual(try rows(#"AddressGroups(groups: ["UQBy", "Abfg", "xY9z"])"#, rightToLeft: rightToLeft), [["UQBy", "Abfg", "xY9z"]], "right to left: \(rightToLeft)")
        }
    }

    func testTheAddressToReceiveAtReadsFromLeftToRight() throws {
        for rightToLeft in [false, true] {
            XCTAssertEqual(try rows(#"AddressGrid(groups: ["UQBy", "4mR3", "kV0p", "9QwE", "rTyU", "iOpA"])"#, rightToLeft: rightToLeft),
                           [["UQBy", "4mR3", "kV0p"], ["9QwE", "rTyU", "iOpA"]], "right to left: \(rightToLeft)")
        }
    }

    func testTheAddressRoundTheCodeStartsAtTheSamePlace() throws {
        for rightToLeft in [false, true] {
            let runtime = try root(#"ReceiveAddressRing(ring: "UQBY 4MR3 KV0P", g: ["size": 12, "offset": 0, "tracking": 0, "inset": 0], moving: false, width: 700, id: "ring")"#, rightToLeft: rightToLeft)
            var ring: Element?
            runtime.root.forEachDescendant { if $0.style.id == "ring" { ring = $0 } }
            let text = try XCTUnwrap(ring), box = try XCTUnwrap(text.parent)
            XCTAssertFalse(box.rightToLeft)
            XCTAssertEqual(text.frame.width, 700)
            XCTAssertEqual(text.frame.minX, 0, "right to left: \(rightToLeft)")
        }
    }
}
