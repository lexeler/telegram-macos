@testable import LoomAppsCore
import LoomCore
import XCTest

final class LoomAppPictureTests: XCTestCase {
    private var time = 0.0
    private let spec = LoomAppWindowSpec(epoch: 3, width: 240, height: 160, scale: 1)!

    private func assembler() -> LoomAppPictureAssembler {
        let assembler = LoomAppPictureAssembler { self.time }
        assembler.agree(spec)
        return assembler
    }

    private func bands(_ spec: LoomAppWindowSpec? = nil, epoch: Int? = nil) -> [LoomAppFrame] {
        let spec = spec ?? self.spec
        return LoomAppPictureBands.frames(epoch: epoch ?? spec.epoch, width: spec.pixelWidth, height: spec.pixelHeight, pixels: Data((0..<spec.pixelBytes).map { UInt8(truncatingIfNeeded: $0 &* 7) }))!
    }

    private func violation(_ frame: LoomAppFrame, in assembler: LoomAppPictureAssembler) -> LoomAppPictureViolation? {
        do {
            _ = try assembler.accept(frame)
            return nil
        } catch {
            return error as? LoomAppPictureViolation
        }
    }

    func testBandsPutTogetherTheWholePicture() throws {
        let all = bands()
        XCTAssertGreaterThan(all.count, 0)
        let assembler = assembler()
        var result: LoomAppPicture?
        for (index, frame) in all.enumerated() {
            let picture = try assembler.accept(frame)
            if index < all.count - 1 { XCTAssertNil(picture) } else { result = picture }
        }
        XCTAssertEqual(result?.pixels, Data((0..<spec.pixelBytes).map { UInt8(truncatingIfNeeded: $0 &* 7) }))
        XCTAssertEqual(result?.spec, spec)
    }

    func testALargePictureIsCutIntoBandsThatFitTheWire() throws {
        let big = LoomAppWindowSpec(epoch: 1, width: 1600, height: 1200, scale: 2)!
        let all = bands(big)
        XCTAssertGreaterThan(all.count, 7)
        XCTAssertTrue(all.allSatisfy { $0.blob.count <= LoomAppPictureBands.maximumBandBytes && LoomAppWire.encode($0) != nil })
        XCTAssertEqual(all.reduce(0) { $0 + $1.blob.count }, big.pixelBytes)
        let assembler = LoomAppPictureAssembler { 0 }
        assembler.agree(big)
        XCTAssertEqual(try all.compactMap { try assembler.accept($0) }.first?.pixels.count, big.pixelBytes)
    }

    func testTwoPicturesOneAfterTheOther() throws {
        let assembler = assembler()
        for _ in 0..<2 {
            time += 0.1
            XCTAssertEqual(try bands().compactMap { try assembler.accept($0) }.count, 1)
        }
    }

    func testABlobOfTheWrongLengthIsAViolation() {
        let assembler = assembler()
        let first = bands()[0]
        for blob in [first.blob.dropLast(), first.blob + [0], Data()] {
            XCTAssertEqual(violation(LoomAppFrame(.picture, first.fields, blob: Data(blob)), in: assembler), .wrongLength)
        }
    }

    func testRowsThatReachPastThePictureAreAViolation() {
        let assembler = assembler()
        var fields = bands()[0].fields
        fields["y"] = .int(spec.pixelHeight)
        XCTAssertEqual(violation(LoomAppFrame(.picture, fields, blob: bands()[0].blob), in: assembler), .wrongLength)
        fields["y"] = .int(-1)
        XCTAssertEqual(violation(LoomAppFrame(.picture, fields, blob: bands()[0].blob), in: assembler), .wrongLength)
        fields["y"] = .int(0)
        fields["rows"] = .int(0)
        XCTAssertEqual(violation(LoomAppFrame(.picture, fields), in: assembler), .wrongLength)
        fields["rows"] = .int(spec.pixelHeight + 1)
        XCTAssertEqual(violation(LoomAppFrame(.picture, fields, blob: bands()[0].blob), in: assembler), .wrongLength)
    }

    func testAPictureOfAnotherSizeIsAViolation() {
        let assembler = assembler()
        let larger = LoomAppWindowSpec(epoch: 3, width: 300, height: 160, scale: 1)!
        XCTAssertEqual(violation(bands(larger)[0], in: assembler), .wrongSize)
        let sharper = LoomAppWindowSpec(epoch: 3, width: 240, height: 160, scale: 2)!
        XCTAssertEqual(violation(bands(sharper)[0], in: assembler), .wrongSize)
    }

    func testAPictureOfAnEarlierEpochIsDroppedAndOneOfALaterEpochIsAViolation() throws {
        let assembler = assembler()
        XCTAssertEqual(try bands(epoch: 2).compactMap { try assembler.accept($0) }.count, 0)
        XCTAssertEqual(violation(bands(epoch: 4)[0], in: assembler), .futureEpoch)
    }

    func testAPictureBeforeAnyWindowIsAgreedIsAViolation() {
        XCTAssertEqual(violation(bands()[0], in: LoomAppPictureAssembler { 0 }), .notAgreed)
    }

    func testBandsOutOfOrderOrRepeatedAreAViolation() throws {
        // 1000 x 300 points is 1.2 MB: two bands
        let big = LoomAppWindowSpec(epoch: 3, width: 1000, height: 300, scale: 1)!
        let all = bands(big)
        XCTAssertEqual(all.count, 2)
        func fresh() -> LoomAppPictureAssembler {
            let assembler = LoomAppPictureAssembler { self.time }
            assembler.agree(big)
            return assembler
        }
        XCTAssertEqual(violation(all[1], in: fresh()), .outOfOrder)
        let repeating = fresh()
        _ = try repeating.accept(all[0])
        XCTAssertEqual(violation(all[0], in: repeating), .outOfOrder)
        let whole = fresh()
        XCTAssertNil(try whole.accept(all[0]))
        XCTAssertNotNil(try whole.accept(all[1]))
    }

    func testAgreeingAgainDropsAHalfPicture() throws {
        let all = bands()
        let assembler = assembler()
        _ = try assembler.accept(all[0])
        assembler.agree(LoomAppWindowSpec(epoch: 4, width: 240, height: 160, scale: 1)!)
        XCTAssertEqual(try bands(epoch: 4).compactMap { try assembler.accept($0) }.count, 1)
    }

    func testMissingFieldsAndOtherMessagesAreViolations() {
        let assembler = assembler()
        XCTAssertEqual(violation(LoomAppFrame(.picture, ["epoch": .int(3)]), in: assembler), .malformed)
        XCTAssertEqual(violation(LoomAppFrame(.picture, ["epoch": .string("3"), "width": .int(1), "height": .int(1), "y": .int(0), "rows": .int(1)]), in: assembler), .malformed)
        XCTAssertEqual(violation(LoomAppFrame(.log), in: assembler), .notAPicture)
    }

    func testPicturesCannotComeFasterThanTheLimit() throws {
        let assembler = assembler()
        var failed = false
        for _ in 0..<(LoomAppPictureAssembler.maximumPicturesPerSecond + 2) {
            do { _ = try bands().compactMap { try assembler.accept($0) } } catch { failed = error as? LoomAppPictureViolation == .tooFast }
        }
        XCTAssertTrue(failed)
        time = 5
        XCTAssertEqual(try bands().compactMap { try assembler.accept($0) }.count, 1)
    }

    func testTooManyBytesInASecondAreAViolation() {
        let big = LoomAppWindowSpec(epoch: 1, width: 1600, height: 1200, scale: 2)!
        let assembler = LoomAppPictureAssembler { 0 }
        assembler.agree(big)
        var seen: LoomAppPictureViolation?
        for _ in 0..<(LoomAppPictureAssembler.maximumBytesPerSecond / big.pixelBytes + 2) {
            for frame in bands(big) {
                do { _ = try assembler.accept(frame) } catch { seen = error as? LoomAppPictureViolation }
                if seen != nil { break }
            }
        }
        XCTAssertEqual(seen, .tooFast)
    }

    func testTheWindowSpecKeepsToTheLimitsOfTheManifest() {
        XCTAssertNil(LoomAppWindowSpec(epoch: 0, width: 360, height: 520, scale: 1))
        XCTAssertNil(LoomAppWindowSpec(epoch: 1, width: 239, height: 520, scale: 1))
        XCTAssertNil(LoomAppWindowSpec(epoch: 1, width: 360, height: 1201, scale: 1))
        XCTAssertNil(LoomAppWindowSpec(epoch: 1, width: 360, height: 520, scale: 3))
        let spec = LoomAppWindowSpec(epoch: 5, width: 360, height: 520, scale: 2)
        XCTAssertEqual(spec.flatMap { LoomAppWindowSpec($0.frame) }, spec)
        XCTAssertNil(LoomAppWindowSpec(LoomAppFrame(.window, ["epoch": .int(1), "width": .string("360"), "height": .int(520), "scale": .int(1)])))
    }

    func testTheNewMessagesGoTheRightWay() {
        XCTAssertTrue(LoomAppMessage.window.fromTelegram)
        XCTAssertTrue(LoomAppMessage.input.fromTelegram)
        XCTAssertFalse(LoomAppMessage.picture.fromTelegram)
        for frame in bands().prefix(2) {
            let encoded = LoomAppWire.encode(frame)
            var reader = LoomAppFrameReader()
            XCTAssertEqual(try reader.append(XCTUnwrap(encoded)), [frame])
        }
    }
}
