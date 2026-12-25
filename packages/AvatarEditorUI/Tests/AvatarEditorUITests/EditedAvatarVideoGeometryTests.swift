import Foundation
import XCTest
#if !canImport(CoreGraphics)
import LoomGeometry
#endif
@testable import AvatarEditorUI

final class EditedAvatarVideoGeometryTests: XCTestCase {
    func testEditedAvatarVideoGeometryMatchesCoreGraphicsWhenRotatedAndClipped() throws {
        let natural = CGSize(width: 1920, height: 1080)
        let cases: [(CGAffineTransform, CGRect, CGSize)] = [
            (CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0), CGRect(x: 210, y: 310, width: 160, height: 160), CGSize(width: 300, height: 400)),
            (CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1920), CGRect(x: -35, y: -25, width: 180, height: 180), CGSize(width: 300, height: 400)),
            (CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 1920, ty: 1080), CGRect(x: -20, y: 120, width: 450, height: 220), CGSize(width: 400, height: 225)),
        ]
        for (cgTransform, selection, viewSize) in cases {
            let expectedBounds = CGRect(origin: .zero, size: natural).applying(cgTransform)
            let expectedBaseTransform = cgTransform.concatenating(CGAffineTransform(translationX: -expectedBounds.minX, y: -expectedBounds.minY))
            let base = try XCTUnwrap(EditedAvatarVideoGeometry(naturalSize: natural, transform: AffineTransform(m11: cgTransform.a, m12: cgTransform.b, m21: cgTransform.c, m22: cgTransform.d, tX: cgTransform.tx, tY: cgTransform.ty)))
            XCTAssertEqual(base.size.width, expectedBounds.size.width, accuracy: 1e-9)
            XCTAssertEqual(base.size.height, expectedBounds.size.height, accuracy: 1e-9)
            assertTransformEqual(base.transform, expectedBaseTransform)

            let scaleX = expectedBounds.size.width / viewSize.width
            let scaleY = expectedBounds.size.height / viewSize.height
            let rect = CGRect(x: selection.minX * scaleX, y: selection.minY * scaleY, width: selection.width * scaleX, height: selection.height * scaleY)
            let bounded = rect.intersection(CGRect(origin: .zero, size: expectedBounds.size))
            let side = min(bounded.width, bounded.height)
            let outputSide = max(16, floor(side / 16) * 16)
            let scale = outputSide / side
            let expectedCroppedTransform = expectedBaseTransform
                .concatenating(CGAffineTransform(translationX: -bounded.minX, y: -bounded.minY))
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            let cropped = try XCTUnwrap(base.cropped(selection: selection, viewSize: viewSize))
            XCTAssertEqual(cropped.size.width, outputSide, accuracy: 1e-9)
            XCTAssertEqual(cropped.size.height, outputSide, accuracy: 1e-9)
            assertTransformEqual(cropped.transform, expectedCroppedTransform)
        }
        let rotated = try XCTUnwrap(EditedAvatarVideoGeometry(naturalSize: natural, transform: AffineTransform(rotationByRadians: .pi / 2)))
        XCTAssertNil(rotated.cropped(selection: CGRect(x: 320, y: 10, width: 80, height: 80), viewSize: CGSize(width: 300, height: 400)))
    }

    private func assertTransformEqual(_ lhs: AffineTransform, _ rhs: CGAffineTransform) {
        XCTAssertEqual(lhs.m11, rhs.a, accuracy: 1e-9)
        XCTAssertEqual(lhs.m12, rhs.b, accuracy: 1e-9)
        XCTAssertEqual(lhs.m21, rhs.c, accuracy: 1e-9)
        XCTAssertEqual(lhs.m22, rhs.d, accuracy: 1e-9)
        XCTAssertEqual(lhs.tX, rhs.tx, accuracy: 1e-9)
        XCTAssertEqual(lhs.tY, rhs.ty, accuracy: 1e-9)
    }
}
