import LoomCore
@_spi(LoomDesktop) import LoomTools
import XCTest

final class FixtureDocumentTests: XCTestCase {
    private let needLayoutOrThePlatformDateFormat: Set<String> = [
        "join date follows the Telegram language",
        "requested and joined people open their profile",
        "the expiry date follows the Telegram language",
        "channel requests show the date below the name and open peer info",
        "the primary link comes first and admins precede revoked links",
    ]

    private func run(_ screen: String, tests expected: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        LoomHostProfile.current = .telegram
        let report = try LoomDocumentRunner.run(screen)
        let ran = report.tests.filter { !needLayoutOrThePlatformDateFormat.contains($0.name) }
        XCTAssertEqual(ran.filter { !$0.passed }.map { "\($0.name): \($0.error ?? "")" }, [], file: file, line: line)
        XCTAssertEqual(ran.count, expected, "\(screen) runs \(ran.count) fixtures", file: file, line: line)
    }

    func testLinks() throws { try run("invite.links", tests: 8) }
    func testDetails() throws { try run("invite.details", tests: 10) }
    func testEdit() throws { try run("invite.edit", tests: 13) }
    func testJoinPreview() throws { try run("invite.joinPreview", tests: 9) }
    func testRequestJoin() throws { try run("invite.requestJoin", tests: 5) }
    func testPrivacyLimited() throws { try run("invite.privacyLimited", tests: 6) }
    func testJoinRequests() throws { try run("invitelinks.joinrequests", tests: 10) }
    func testQr() throws { try run("invite.qr", tests: 3) }
}
