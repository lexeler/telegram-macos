import Foundation
import LoomDocumentTesting
import XCTest

final class ChannelSettingsDocumentTests: XCTestCase {
    private static let folder: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("Sources/ChannelSettingsUI/Loom")
    }()

    private let needsLayout: Set<String> = ["revoke list sorts newest first and hides when under limit or collectible"]

    private func assertPasses(_ name: String, atLeast count: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let outcome = try LoomDocumentTesting.play(name, in: Self.folder, skipping: needsLayout)
        XCTAssertGreaterThanOrEqual(outcome.count, count, "\(name) lost tests", file: file, line: line)
        XCTAssertEqual(outcome.failures, [], file: file, line: line)
    }

    func testDiscussionGroupLinking() throws { try assertPasses("channel.discussion", atLeast: 7) }
    func testGroupEmojiPackLink() throws { try assertPasses("channel.groupemojipack", atLeast: 1) }
    func testGroupStickerSet() throws { try assertPasses("channel.groupstickerset", atLeast: 2) }
    func testInactiveChannels() throws { try assertPasses("channel.inactive", atLeast: 9) }
    func testChannelReactions() throws { try assertPasses("channel.reactions", atLeast: 8) }
    func testSuggestedPosts() throws { try assertPasses("channel.suggestpost", atLeast: 10) }
    func testChannelVisibility() throws { try assertPasses("channel.visibility", atLeast: 6) }
    func testForumSettings() throws { try assertPasses("forum.settings", atLeast: 5) }
    func testForumTopic() throws { try assertPasses("forum.topic", atLeast: 9) }
    func testPeerInfoReactions() throws { try assertPasses("peerinfo.reactions", atLeast: 6) }
    func testDiscussionConfirmation() throws { try assertPasses("channel.discussion.set", atLeast: 5) }
    func testBroadcastGroupConversion() throws { try assertPasses("gigagroup.landing", atLeast: 4) }
}
