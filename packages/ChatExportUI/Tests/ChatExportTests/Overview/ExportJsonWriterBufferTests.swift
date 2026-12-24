import Foundation
import XCTest
@testable import ChatExport

final class ExportJsonWriterBufferTests: XCTestCase {
    private func makeDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ExportJsonWriterBufferTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func message(_ index: Int) -> [String: Any] {
        ["id": index, "text": String(repeating: "word \(index) ", count: 100), "type": "message"]
    }

    private func size(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
    }

    func testAWriterThatIsReleasedWithoutFinishStillWritesWhatItHolds() throws {
        let directory = makeDirectory()
        let url = directory.appendingPathComponent("result.json")
        var writer: ExportJsonWriter? = ExportJsonWriter(baseURL: directory)
        try writer?.begin(about: "x")
        writer?.beginChats(about: "y")
        writer?.beginChat(name: "n", type: "personal_chat", id: 1)
        for index in 0 ..< 3 {
            writer?.appendMessage(message(index))
        }
        let before = size(url)
        writer = nil
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertGreaterThan(size(url), before)
        for index in 0 ..< 3 {
            XCTAssertTrue(text.contains("\"id\" : \(index)"), "message \(index)")
        }
    }

    func testTheEndOfAChatAndOfASectionAreOnDiskBeforeFinish() throws {
        let directory = makeDirectory()
        let url = directory.appendingPathComponent("result.json")
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: "x")
        writer.writeSection("contacts", object: ["name": "A"])
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("\"contacts\""))
        writer.beginChats(about: "y")
        writer.beginChat(name: "n", type: "personal_chat", id: 1)
        writer.appendMessage(message(1))
        writer.endChat()
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).hasSuffix("]\n}"))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\"id\" : 1").count, 2)
        writer.finish()
    }

    func testMessagesReachTheFileInBlocksSoAnInterruptionLosesLessThanOneBlock() throws {
        let directory = makeDirectory()
        let url = directory.appendingPathComponent("result.json")
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: "x")
        writer.beginChats(about: "y")
        writer.beginChat(name: "n", type: "personal_chat", id: 1)
        let start = size(url)
        var appended = 0
        for index in 0 ..< 400 {
            let object = message(index)
            writer.appendMessage(object)
            appended += (try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])).count + 2
            if index == 20 {
                XCTAssertEqual(size(url), start, "a small amount stays in memory")
            }
            XCTAssertLessThan(appended - (size(url) - start), (1 << 16) + 2_000, "message \(index)")
        }
        XCTAssertGreaterThan(size(url) - start, appended / 2)
        writer.endChat()
        writer.finish()
        XCTAssertNil(writer.writeError)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let list = try XCTUnwrap((root["chats"] as? [String: Any])?["list"] as? [[String: Any]])
        XCTAssertEqual((list.first?["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? Int }, Array(0 ..< 400))
    }

    func testAFailureInTheMiddleIsReportedOnceAndNothingIsWrittenAfterIt() throws {
        let directory = makeDirectory()
        let url = directory.appendingPathComponent("result.json")
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: "x")
        writer.beginChats(about: "y")
        writer.beginChat(name: "n", type: "personal_chat", id: 1)
        writer.appendMessage(message(0))
        let readOnly = try FileHandle(forReadingFrom: url)
        let working = writer.handle
        writer.handle = readOnly
        defer { readOnly.closeFile() }
        var messages = 1
        while writer.writeError == nil, messages < 1_000 {
            writer.appendMessage(message(messages))
            messages += 1
        }
        let first = try XCTUnwrap(writer.writeError as NSError?)
        XCTAssertGreaterThan(messages, 10, "the error is found when a block is sent, not at every message")
        let written = size(url)
        writer.handle = working
        writer.appendMessage(message(5_000))
        writer.endChat()
        writer.finish()
        XCTAssertTrue(writer.writeError as NSError? === first)
        XCTAssertEqual(size(url), written)
    }

    func testAMessageWithANumberJsonCannotHoldIsWrittenAsAnEmptyObjectBetweenItsNeighbours() throws {
        let directory = makeDirectory()
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: "x")
        writer.beginChats(about: "y")
        writer.beginChat(name: "n", type: "personal_chat", id: 1)
        writer.appendMessage(["id": 1])
        writer.appendMessage(["id": 2, "latitude": Double.nan])
        writer.appendMessage(["id": 3, "latitude": Double.infinity])
        writer.appendMessage(["id": 4])
        writer.endChat()
        let url = writer.finish()
        XCTAssertNil(writer.writeError)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let list = try XCTUnwrap((root["chats"] as? [String: Any])?["list"] as? [[String: Any]])
        let messages = try XCTUnwrap(list.first?["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["id"] as? Int }, [1, nil, nil, 4])
        XCTAssertEqual(messages.map(\.count), [1, 0, 0, 1])
    }

    #if os(Linux)
    func testAFullDiskIsReportedWithItsErrorAndKeepsTheBytesThatFitted() throws {
        let directory = makeDirectory()
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: "x")
        writer.beginChats(about: "y")
        writer.beginChat(name: "n", type: "personal_chat", id: 1)
        let working = writer.handle
        writer.handle = try FileHandle(forWritingTo: URL(fileURLWithPath: "/dev/full"))
        defer { writer.handle?.closeFile() }
        var messages = 0
        while writer.writeError == nil, messages < 1_000 {
            writer.appendMessage(message(messages))
            messages += 1
        }
        let error = try XCTUnwrap(writer.writeError as NSError?)
        XCTAssertEqual(error.domain, NSPOSIXErrorDomain)
        XCTAssertEqual(error.code, Int(ENOSPC))
        XCTAssertGreaterThan(messages, 10)
        writer.endChat()
        writer.finish()
        XCTAssertTrue(writer.writeError as NSError? === error)
        working?.closeFile()
    }
    #endif
}
