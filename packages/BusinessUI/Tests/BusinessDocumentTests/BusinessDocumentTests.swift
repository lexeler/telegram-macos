import Foundation
import LoomDocumentTesting
import XCTest

final class BusinessDocumentTests: XCTestCase {
    private static let folder: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("Sources/BusinessUI/Loom")
    }()

    private let readsTheClock: Set<String> = ["the custom schedule formats its dates in the document"]

    private func assertPasses(_ name: String, atLeast count: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let outcome = try LoomDocumentTesting.play(name, in: Self.folder, skipping: readsTheClock)
        XCTAssertGreaterThanOrEqual(outcome.count, count, "\(name) lost tests", file: file, line: line)
        XCTAssertEqual(outcome.failures, [], file: file, line: line)
    }

    func testWorkingHoursRules() throws { try assertPasses("business.hours", atLeast: 16) }
    func testWorkingHoursOfOneDay() throws { try assertPasses("business.hours.day", atLeast: 6) }
    func testTimeZonePicker() throws { try assertPasses("business.timezones", atLeast: 3) }
    func testGreetingAndAwayMessages() throws { try assertPasses("business.message", atLeast: 12) }
    func testQuickReplies() throws { try assertPasses("business.quickreplies", atLeast: 4) }
    func testQuickReplyName() throws { try assertPasses("business.quickreplyname", atLeast: 3) }
    func testBusinessLocation() throws { try assertPasses("business.location", atLeast: 8) }
    func testBusinessIntro() throws { try assertPasses("business.intro", atLeast: 4) }
    func testChatbot() throws { try assertPasses("business.chatbot", atLeast: 10) }
    func testChatLinks() throws { try assertPasses("business.links", atLeast: 8) }
    func testChatLinkName() throws { try assertPasses("business.linkname", atLeast: 2) }
}
