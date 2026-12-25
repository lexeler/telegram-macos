import Foundation
@testable import GalleryRules
import LoomUI
import XCTest
#if os(macOS)
import AppKit
#endif

final class PictureInPictureDragTests: XCTestCase {
    private func openWindow(showing view: LoomView) -> (window: LoomPlatformWindow, move: (CGPoint) -> Void) {
        #if os(macOS)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        #else
        let window = LoomPresentedWindow(size: view.frame.size)
        window.fill(with: view)
        #endif
        window.setFrameOrigin(CGPoint(x: 300, y: 400))
        return (window, { window.setFrameOrigin($0) })
    }

    func testAPipWindowFollowsThePointer() {
        let view = LoomView(frame: CGRect(x: 0, y: 0, width: 250, height: 140))
        let (window, move) = openWindow(showing: view)
        let grabbed = CGPoint(x: 40, y: 30)
        for distance in [CGPoint(x: 25, y: 60), CGPoint(x: -70, y: -15), CGPoint(x: 0, y: 1)] {
            let pointer = CGPoint(x: grabbed.x + distance.x, y: grabbed.y + distance.y)
            let target = window.convertPoint(toScreen: view.convert(pointer, to: nil))
            move(view.windowOrigin(window.frame.origin, draggedBy: distance))
            XCTAssertEqual(window.convertPoint(toScreen: view.convert(grabbed, to: nil)), target)
        }
    }
}
