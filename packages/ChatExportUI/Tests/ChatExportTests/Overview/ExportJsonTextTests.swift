import Foundation
import XCTest
@testable import ChatExport

#if !canImport(Darwin)
final class ExportJsonTextTests: XCTestCase {
    private func expected(_ object: [String: Any]) throws -> [UInt8] {
        [UInt8](try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]))
    }

    func testEdgeObjectsMatchFoundation() throws {
        var cases: [[String: Any]] = [
            [:],
            ["a": [String: Any]()],
            ["a": [Any]()],
            ["a": [[String: Any]()]],
            ["b": 1, "a": "x\u{0}y\u{1f}z\u{7f}"],
            ["k_a": true, "k": false, "k_b": Int64.min, "kk": Int32.max, "z": Int.max],
            ["list": [["type": "bold", "text": "w"] as [String: Any], ["type": "plain", "text": "é🌍"] as [String: Any]]],
            ["names": ["a", "b", ""] as [String]],
            ["latitude": 55.7558, "longitude": -37.6173, "whole": 496.0, "small": 0.0001, "third": 1.0 / 3.0, "big": 123456789012345.0],
            ["contact_information": ["first_name": "a", "last_name": "b"] as [String: String]],
            ["deep": ["deep": ["deep": [1, "x", [String: Any]()] as [Any]] as [String: Any]] as [String: Any]],
        ]
        let scalars: [UInt32] = Array(0 ... 0x20) + [0x22, 0x2f, 0x5c, 0x7f, 0x80, 0x9f, 0xa0, 0x2028, 0x2029, 0xfeff, 0x301, 0x416, 0x5b57, 0xfffd, 0x1f600, 0x10ffff]
        for value in scalars {
            cases.append(["s": String(Unicode.Scalar(value)!)])
        }
        for object in cases {
            XCTAssertEqual(ExportJsonText.prettySorted(object), try expected(object), "\(object)")
        }
    }

    func testRandomObjectsMatchFoundation() throws {
        var state: UInt64 = 0x9e37_79b9_7f4a_7c15
        func next(_ bound: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(bound))
        }
        let pool: [UInt32] = Array(0 ... 0x20) + [0x22, 0x2f, 0x5c, 0x7f, 0x2028, 0xfeff, 0x301, 0x5b57, 0x1f600, 0x41, 0x7a]
        func string() -> String {
            var scalars = String.UnicodeScalarView()
            for _ in 0 ..< next(10) {
                scalars.append(Unicode.Scalar(pool[next(pool.count)])!)
            }
            return String(scalars)
        }
        func key() -> String {
            String((0 ..< 1 + next(5)).map { _ in Array("abcxyz_")[next(7)] })
        }
        func value(_ depth: Int) -> Any {
            switch next(depth > 2 ? 5 : 8) {
            case 0, 1: return string()
            case 2: return Int(truncatingIfNeeded: state) >> next(60)
            case 3: return next(2) == 0
            case 4: return Int64(truncatingIfNeeded: state)
            case 5: return object(depth + 1)
            case 6: return (0 ..< next(4)).map { _ in object(depth + 1) }
            default: return (0 ..< next(4)).map { _ in string() }
            }
        }
        func object(_ depth: Int) -> [String: Any] {
            var result: [String: Any] = [:]
            for _ in 0 ..< next(6) {
                result[key()] = value(depth)
            }
            return result
        }
        for _ in 0 ..< 3000 {
            let candidate = object(0)
            XCTAssertEqual(ExportJsonText.prettySorted(candidate), try expected(candidate), "\(candidate)")
        }
    }

    func testValuesItCannotWriteTheSameWayAreLeftToFoundation() {
        XCTAssertNil(ExportJsonText.prettySorted(["latitude": 1e20]))
        XCTAssertNil(ExportJsonText.prettySorted(["latitude": 0.0]))
        XCTAssertNil(ExportJsonText.prettySorted(["latitude": Double.nan]))
        XCTAssertNil(ExportJsonText.prettySorted(["latitude": Float(1.5)]))
        XCTAssertNil(ExportJsonText.prettySorted(["k_1": 1, "k_10": 2, "k_2": 3]))
        XCTAssertNil(ExportJsonText.prettySorted(["Key": 1]))
        XCTAssertNil(ExportJsonText.prettySorted(["a": NSNull()]))
        XCTAssertNil(ExportJsonText.prettySorted(["a": [1, 2] as [Int]]))
    }

    func testNumbersAndOddStringsMatchFoundation() throws {
        var state: UInt64 = 0x2545_f491_4f6c_dd1d
        func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
        var numbers: [Double] = [0.0001, 0.0001.nextUp, 0.0001.nextDown, 1e15.nextDown, 1e15, 999_999_999_999_999.9, 0.1 + 0.2, 1.0, -1.0, -0.5, 100.0, 1e14, 123_456.789_012, 55.7558, -179.99999999, 5e-324, .greatestFiniteMagnitude, .infinity, -.infinity, .nan, -0.0, 0.0]
        for _ in 0 ..< 20_000 {
            let exponent = Double(Int(next() % 20) - 4)
            let value = Double(next() >> 11) / Double(1 << 53) * pow(10, exponent)
            numbers.append(next() % 2 == 0 ? value : -value)
            numbers.append((value * 1_000).rounded() / 1_000)
        }
        var written = 0
        for number in numbers {
            let object: [String: Any] = ["latitude": number, "list": [number] as [Any]]
            let bytes = ExportJsonText.prettySorted(object)
            if number.isFinite, number.magnitude >= 0.0001, number.magnitude < 1e15 {
                written += 1
                XCTAssertEqual(bytes, [UInt8](try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])), "\(number)")
            } else {
                XCTAssertNil(bytes, "\(number)")
            }
        }
        XCTAssertGreaterThan(written, 30_000)
        let lone = String(decoding: [0xD800, 0x41, 0xDC00, 0xD83D, 0xDE00], as: UTF16.self)
        let object: [String: Any] = ["s": lone, "t": [lone] as [String]]
        XCTAssertEqual(ExportJsonText.prettySorted(object), [UInt8](try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])))
    }

    func testNumberObjectsAndBooleansFromFoundationAreLeftToFoundation() {
        XCTAssertNil(ExportJsonText.prettySorted(["flag": NSNumber(value: true)]))
        XCTAssertNil(ExportJsonText.prettySorted(["count": NSNumber(value: 1)]))
        XCTAssertNil(ExportJsonText.prettySorted(["list": [NSNumber(value: false)] as [Any]]))
        XCTAssertNil(ExportJsonText.prettySorted(["big": UInt64.max]))
        XCTAssertNil(ExportJsonText.prettySorted(["small": UInt8(3)]))
        XCTAssertNotNil(ExportJsonText.prettySorted(["flag": true, "other": false, "count": 1]))
    }

    func testWriterFileIsTheSameAsWithFoundationAcrossBufferFlushes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ExportJsonTextTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: "x")
        writer.beginChats(about: "y")
        writer.beginChat(name: "n", type: "personal_chat", id: 1)
        var messages: [[String: Any]] = []
        for index in 0 ..< 400 {
            var message: [String: Any] = ["id": index, "text": String(repeating: "Привет \"q\" / \(index)\n", count: 1 + index % 40), "type": "message"]
            if index % 10 == 0 { message["location_information"] = ["latitude": 1.5, "longitude": Double(index)] }
            if index % 7 == 0 { message["reply_to_message_id"] = index - 1 }
            messages.append(message)
            writer.appendMessage(message)
        }
        writer.endChat()
        let url = writer.finish()
        XCTAssertNil(writer.writeError)
        let body = try messages.map { String(decoding: try expected($0), as: UTF8.self) }.joined(separator: ",\n")
        let text = "{\n\"about\": \"x\",\n\"chats\": {\n\"about\": \"y\",\n\"list\": [\n{\n\"name\": \"n\",\n\"type\": \"personal_chat\",\n\"id\": 1,\n\"messages\": [\n\(body)]\n}\n]\n}\n}\n"
        XCTAssertGreaterThan(text.utf8.count, 1 << 17)
        XCTAssertEqual(try Data(contentsOf: url), Data(text.utf8))
    }
}
#endif
