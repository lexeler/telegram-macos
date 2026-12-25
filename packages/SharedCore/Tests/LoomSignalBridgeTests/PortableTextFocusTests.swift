#if !os(macOS)
import Foundation
import LoomCore
import LoomNavigation
import LoomUI
import XCTest
@testable import LoomSignalBridge

final class PortableTextFocusTests: XCTestCase {
    private let nowhere = NSRange(location: NSNotFound, length: 0)

    private func makeEditor(in window: PortableWindow) -> (LoomTypesetEditor, LoomView) {
        let view = LoomView(document: Document(nodes: [Node(kind: .spacer)]), frame: CGRect(x: 0, y: 0, width: 200, height: 40), trust: .app), editor = LoomTypesetEditor()
        editor.attach(to: view)
        window.root.addSubview(view)
        return (editor, view)
    }

    func testAWindowComposesOnlyWhileTheFocusedEditorHoldsMarkedText() {
        let window = PortableWindow(size: CGSize(width: 200, height: 100)), (editor, view) = makeEditor(in: window)
        XCTAssertFalse(window.isComposingText)
        window.makeFirstResponder(view)
        editor.insert("a", replacing: nowhere)
        XCTAssertFalse(window.isComposingText)

        editor.mark("ni", selecting: NSRange(location: 2, length: 0), replacing: nowhere)
        XCTAssertEqual(editor.markedRange, NSRange(location: 1, length: 2))
        XCTAssertTrue(window.isComposingText)
        editor.insert("你", replacing: nowhere)
        XCTAssertEqual(editor.string, "a你")
        XCTAssertFalse(window.isComposingText)

        editor.mark("ha", selecting: NSRange(location: 2, length: 0), replacing: nowhere)
        XCTAssertTrue(window.isComposingText)
        window.makeFirstResponder(nil)
        XCTAssertFalse(window.isComposingText)
    }
}
#endif
