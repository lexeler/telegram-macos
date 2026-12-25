import Foundation
import LoomDocumentTesting
import XCTest

final class FixtureDocumentTests: XCTestCase {
    private static let folder: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("Sources/InviteLinksUI/Loom")
    }()

    private let needLayoutOrThePlatformDateFormat: Set<String> = [
        "join date follows the Telegram language",
        "requested and joined people open their profile",
        "the expiry date follows the Telegram language",
        "channel requests show the date below the name and open peer info",
        "the primary link comes first and admins precede revoked links",
    ]

    private func run(_ screen: String, tests expected: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let outcome = try LoomDocumentTesting.play(screen, in: Self.folder, skipping: needLayoutOrThePlatformDateFormat)
        XCTAssertEqual(outcome.failures, [], file: file, line: line)
        XCTAssertEqual(outcome.count, expected, "\(screen) runs \(outcome.count) fixtures", file: file, line: line)
    }

    func testLinks() throws { try run("invite.links", tests: 9) }
    func testDetails() throws { try run("invite.details", tests: 12) }
    func testEdit() throws { try run("invite.edit", tests: 14) }
    func testJoinPreview() throws { try run("invite.joinPreview", tests: 9) }
    func testRequestJoin() throws { try run("invite.requestJoin", tests: 5) }
    func testPrivacyLimited() throws { try run("invite.privacyLimited", tests: 6) }
    func testJoinRequests() throws { try run("invitelinks.joinrequests", tests: 11) }
    func testQr() throws { try run("invite.qr", tests: 3) }
}
