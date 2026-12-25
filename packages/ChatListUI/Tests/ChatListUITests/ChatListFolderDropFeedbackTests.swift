import InputDataUI
import XCTest
import LoomCore
import LoomCompiler
import LoomUI
@testable import ChatListUI

private func field(_ value: Value?, _ key: String) -> Value? {
    if case let .record(record)? = value { return record[key] }
    return nil
}

func testPicture() -> LoomPixelImage {
    #if os(macOS)
    return CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    #else
    return LoomPixelImage(width: 4, height: 4, bytesPerRow: 16, pixels: [UInt8](repeating: 255, count: 64))!
    #endif
}

final class DragFeedbackTests: XCTestCase {
    func testTargetWaveReplacesThreePartsAndCleansUp() throws {
        let source = """
        VStack(spacing: 0) {
            HStack {
                Rect().frame(width: 32, height: 32).background(.accent).id("icon")
                Rect().frame(width: 12, height: 12).background(.text).id("badge")
                Text("Folder").font(size: 10).frame(width: 40, height: 12).id("title")
            }.frame(height: 60).id("row")
        }
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 140, height: 140))
        let window = TestWindow.hosting(view)
        defer { window.close() }
        view.updateNow()
        let targets = ChatListFolderLoomTargets(view: view)
        targets.update([("row", ["icon", "badge", "title"])])
        let row = try XCTUnwrap(targets.row("row"))
        let contents = try XCTUnwrap(targets.contents("row"))
        XCTAssertEqual(contents.count, 3)
        let images = contents.map { _ in testPicture() }
        let overlay = ChatListFolderDropOverlay(frame: view.bounds, theme: view.theme)
        view.addSubview(overlay.view)
        let highlight = ChatListFolderDropHighlight(overlay: overlay)
        let identity = NSObject()
        let feedback = ChatListFolderDropFeedback(filterId: 1, row: row, contents: contents, overlay: overlay,
                                                 appearance: (identity, true, { [(images[0], images[1], images[2]), (images[1], images[1], images[1]), (images[2], images[0], images[2])] }), highlight: highlight)
        XCTAssertTrue(feedback.matches(filterId: 1, contents: contents))
        XCTAssertTrue(feedback.geometryMatches)
        let before = feedback.originalHighlightFrame
        feedback.update(scale: 1.5, selected: true, offset: 5)
        XCTAssertNotEqual(feedback.highlightFrame, before)
        let replicas = try XCTUnwrap(overlay.runtime.value(of: "replicas")?.asList)
        XCTAssertEqual(replicas.count, 3)
        XCTAssertTrue(replicas.allSatisfy { field($0, "banded")?.isTruthy == true && field($0, "still")?.isTruthy == false })
        XCTAssertTrue(replicas.allSatisfy { field($0, "idle")?.asString?.isEmpty == false })
        XCTAssertEqual(replicas.filter { field($0, "accent")?.asString?.isEmpty == false }.count, 2)
        XCTAssertEqual(replicas.filter { field($0, "hover")?.asString?.isEmpty == false }.count, 2)
        XCTAssertNil(overlay.runtime.value(of: "plates")?.asList?.first)
        feedback.remove()
        XCTAssertEqual(overlay.runtime.value(of: "replicas")?.asList?.count ?? 0, 0)
        highlight.remove()
        overlay.detach()
    }

    func testBackdropPlateFadesInFromTheSourceFrameAndImpactFlashes() throws {
        let source = """
        HStack(spacing: 0) {
            Text("Folder").font(size: 10).frame(width: 40, height: 12).id("title")
        }.frame(width: 120, height: 40).id("row")
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 140, height: 60))
        let window = TestWindow.hosting(view)
        defer { window.close() }
        view.updateNow()
        let targets = ChatListFolderLoomTargets(view: view)
        targets.update([("row", ["title"])])
        let row = try XCTUnwrap(targets.row("row"))
        let contents = try XCTUnwrap(targets.contents("row"))
        let overlay = ChatListFolderDropOverlay(frame: view.bounds, theme: view.theme)
        view.addSubview(overlay.view)
        let feedback = ChatListFolderDropFeedback(filterId: 1, row: row, contents: contents, overlay: overlay, horizontal: true)
        feedback.update(scale: 1.4, selected: true)
        let plate = try XCTUnwrap(overlay.runtime.value(of: "plates")?.asList?.first)
        XCTAssertTrue(field(plate, "selected")?.isTruthy == true)
        XCTAssertTrue(field(plate, "still")?.isTruthy == false)
        XCTAssertEqual(overlay.runtime.value(of: "replicas")?.asList?.count, 1)
        feedback.remove()
        XCTAssertEqual(overlay.runtime.value(of: "plates")?.asList?.count ?? 0, 0)
        overlay.detach()

        let subviews = view.subviews
        let impact = ChatListFolderDropFeedback(filterId: 1, row: row, contents: contents)
        impact.impact()
        XCTAssertEqual(view.subviews.count, subviews.count + 1)
        impact.remove()
        XCTAssertEqual(view.subviews, subviews)
    }

    func testTravellingHighlightSeedsRetargetsAndReturnsWithoutRestart() throws {
        let overlay = ChatListFolderDropOverlay(frame: CGRect(x: 0, y: 0, width: 80, height: 800), theme: .light)
        let highlight = ChatListFolderDropHighlight(overlay: overlay)
        let first = CGRect(x: 0, y: 20, width: 80, height: 60)
        let far = CGRect(x: 0, y: 660, width: 80, height: 60)
        func band() -> Value? { overlay.runtime.value(of: "band") }
        func frame() -> CGRect { ChatListSlots(band() ?? .null).rect("frame") }
        highlight.seed(first, filterId: 1)
        XCTAssertEqual(frame(), first)
        highlight.move(to: far, filterId: 2, neutral: false)
        XCTAssertEqual(frame(), far)
        XCTAssertEqual(field(band(), "duration")?.asDouble ?? 0, 0.7, accuracy: 0.001)
        let y = try XCTUnwrap(field(field(band(), "tracks"), "y")?.asList)
        XCTAssertEqual(y.count, 31)
        XCTAssertEqual((y.first?.asDouble ?? 0) + far.minY, first.minY, accuracy: 0.001)
        XCTAssertEqual(y.last?.asDouble ?? 1, 0, accuracy: 0.001)
        let remaining = highlight.remaining
        highlight.move(to: far, filterId: 2, neutral: false)
        XCTAssertLessThanOrEqual(highlight.remaining, remaining)
        highlight.move(to: CGRect(x: 0, y: 300, width: 80, height: 60), filterId: 3, neutral: true)
        XCTAssertEqual(overlay.runtime.value(of: "tone"), [.int(0), .int(1)])
        highlight.move(to: first, filterId: 1, neutral: false, settling: true)
        XCTAssertEqual(frame(), first)
        XCTAssertEqual(overlay.runtime.value(of: "tone"), [.int(1), .int(0)])
        highlight.remove()
        XCTAssertEqual(band(), .null)
    }
}
