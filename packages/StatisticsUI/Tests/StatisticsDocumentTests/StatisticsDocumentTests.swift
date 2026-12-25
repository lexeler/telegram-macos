import Foundation
import LoomDocumentTesting
import XCTest

final class StatisticsDocumentTests: XCTestCase {
    private let boostCounterWidth = "the boost counter is as wide as its digits at the widest rounded digit, plus the bolt and insets"
    private let groupBoostActions = "group boost actions keep their targets"
    private let forwardsNextPage = "the end of the public forwards list loads each next page once"

    private func assertPasses(_ name: String, atLeast count: Int, skipping skipped: Set<String> = [], file: StaticString = #filePath, line: UInt = #line) throws {
        let outcome = try LoomDocumentTesting.play(name, in: LaidOutScreen.folder, skipping: skipped)
        XCTAssertGreaterThanOrEqual(outcome.count, count, "\(name) lost tests", file: file, line: line)
        XCTAssertEqual(outcome.failures, [], file: file, line: line)
    }

    private func assertPassesLaidOut(_ name: String, _ block: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let results = try LaidOutScreen.run(name, block: block).tests
        XCTAssertEqual(results.map(\.name), [block], file: file, line: line)
        XCTAssertEqual(results.compactMap(\.error), [], file: file, line: line)
    }

    func testEveryScreenTestFileIsPlayed() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: LaidOutScreen.folder.path).filter { $0.hasSuffix(".test.loom") }
        XCTAssertEqual(Set(files.map { $0.replacingOccurrences(of: ".test.loom", with: "") }), ["channel.booststats", "channel.statistics", "fragment.collectible",
            "monetization.fragment_ads_info", "monetization.promo", "monetization.revenue", "monetization.stars", "monetization.withdraw", "statistics.groups",
            "statistics.message", "stats.sections"])
    }

    func testBoostStatistics() throws {
        try assertPasses("channel.booststats", atLeast: 6, skipping: [boostCounterWidth, groupBoostActions])
        try assertPassesLaidOut("channel.booststats", groupBoostActions)
    }

    func testMessageStatistics() throws {
        try assertPasses("statistics.message", atLeast: 8, skipping: [forwardsNextPage])
        try assertPassesLaidOut("statistics.message", forwardsNextPage)
    }

    func testChannelStatistics() throws { try assertPasses("channel.statistics", atLeast: 10) }
    func testCollectibleSheet() throws { try assertPasses("fragment.collectible", atLeast: 6) }
    func testAdInfo() throws { try assertPasses("monetization.fragment_ads_info", atLeast: 3) }
    func testPromoSheet() throws { try assertPasses("monetization.promo", atLeast: 4) }
    func testRevenue() throws { try assertPasses("monetization.revenue", atLeast: 10) }
    func testStarsBalance() throws { try assertPasses("monetization.stars", atLeast: 6) }
    func testWithdrawal() throws { try assertPasses("monetization.withdraw", atLeast: 5) }
    func testGroupStatistics() throws { try assertPasses("statistics.groups", atLeast: 8) }
    func testStatisticsSections() throws { try assertPasses("stats.sections", atLeast: 2) }
}
