import XCTest
@_spi(LoomTools) import LoomCore
@_spi(LoomDesktop) import LoomTools

final class StatisticsLayoutTests: XCTestCase {
    private let arabic = "مدونة الأخبار العالمية والمحلية اليومية الطويلة جدا التي لا تنتهي أبدا"
    private let screens = ["channel.booststats", "channel.statistics", "fragment.collectible", "monetization.fragment_ads_info", "monetization.promo",
                           "monetization.revenue", "monetization.stars", "monetization.withdraw", "statistics.groups", "statistics.message"]

    private func open(_ name: String, width: Double? = nil, rightToLeft: Bool = false, state: [String: Value] = [:], answers: [String: Value] = [:]) throws -> LaidOutScreen {
        let screen = try LaidOutScreen.open(name) { scenario in
            scenario.state.merge(state) { $1 }
            for (call, answer) in answers { scenario.libraries[call] = .record(LoomRecord(["value": answer])) }
            if let width { scenario.width = width }
            if rightToLeft { scenario.direction = "rtl" }
        }
        screen.runtime.publishViewSize(screen.host.size)
        screen.update()
        return screen
    }

    private func outside(_ screen: LaidOutScreen) throws -> [String] {
        let width = screen.host.size.width
        return screen.shown.filter { $0.frame.minX < -0.5 || $0.frame.maxX > width + 0.5 }.map { "\($0.text) \(Int($0.frame.minX))…\(Int($0.frame.maxX)) of \(Int(width))" }
    }

    private func frame(_ text: String, on screen: LaidOutScreen) throws -> CGRect {
        try XCTUnwrap(screen.shown.first { $0.text == text }, "\(text) is not shown").frame
    }

    func testEveryScreenKeepsItsTextInsideItsOwnWindowAndANarrowOne() throws {
        for name in screens {
            for width in [nil, 320] as [Double?] {
                let screen = try open(name, width: width)
                XCTAssertFalse(screen.shown.isEmpty, "\(name) shows no text")
                XCTAssertEqual(try outside(screen), [], name)
            }
        }
    }

    func testALongRightToLeftNameStaysInItsColumn() throws {
        let views = "9,999,999,999 views"
        let count: Value = 9_999_999_999
        let forwards: Value = ["ready": true, "views": 1, "publicShares": 1, "privateShares": 1, "charts": [],
            "forwards": [["id": "f1", "title": .string(arabic), "date": 1795262400, "views": count, "reactions": count, "shares": count, "avatar": "", "kind": "message"]]]
        let posts: Value = ["ready": true, "loading": false, "overview": [:], "charts": [:],
            "posts": [["id": "p1", "title": .string(arabic), "date": 1795176000, "views": count, "shares": count, "likes": count, "image": "", "story": false, "live": false]]]
        for (name, data) in [("statistics.message", forwards), ("channel.statistics", posts)] {
            let leftToRight = try open(name, width: 320, state: ["data": data])
            let rightToLeft = try open(name, width: 320, rightToLeft: true, state: ["data": data])
            XCTAssertEqual(try outside(leftToRight), [], name)
            XCTAssertEqual(try outside(rightToLeft), [], name)
            XCTAssertLessThanOrEqual(try frame(arabic, on: leftToRight).maxX, try frame(views, on: leftToRight).minX, "\(name): the name runs into the view count")
            XCTAssertGreaterThanOrEqual(try frame(arabic, on: rightToLeft).minX, try frame(views, on: rightToLeft).maxX, "\(name): right to left, the name belongs on the right")
        }
    }

    func testVeryLargeNumbersStayInANarrowWindow() throws {
        let boosts = try open("channel.booststats", width: 320, answers: ["boosts.channel": ["status": ["level": 100, "boosts": 2_500_000, "current": 2_400_000,
            "next": 2_600_000], "prepaid": [], "boosters": [], "boosterCount": 2_500_000, "loadingMore": false, "canLoadMore": false,
            "link": "https://t.me/boost/a_channel_with_a_long_name"]])
        let money: Value = ["amount": 999_999_999_999_999_999, "nanos": 0, "text": "999999999.999999999", "usd": "$99,999,999,999.99"]
        let revenue = try open("monetization.revenue", width: 320, state: ["revenue": ["loaded": true, "isChannel": true, "isCreator": true, "isBot": false, "graphs": [],
            "skeletonCharts": [], "ton": money, "totalTon": money, "stars": money, "totalStars": money, "canWithdrawTon": true, "canWithdrawStars": true, "unlockAt": 0,
            "clockOffset": 0, "tonWithdrawal": true, "adsURL": "", "affiliate": false, "starRows": [], "tonRows": [], "hasStarsHistory": false]])
        XCTAssertTrue(boosts.shown.contains { $0.text == "2,500,000" })
        XCTAssertEqual(try outside(boosts), [])
        XCTAssertEqual(try outside(revenue), [])
    }
}
