import Foundation
import InputDataUI
import InviteLinksUI
import LoomCore
import Postbox
@testable import TelegramCore
import TelegramUtils
import XCTest

final class InviteJoinScreensTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        ThemeBootstrap.install()
    }

    private func flags(channel: Bool = false, broadcast: Bool = false, verified: Bool = false, scam: Bool = false, fake: Bool = false) -> ExternalJoiningChatState.Invite.Flags {
        .init(isChannel: channel, isBroadcast: broadcast, isPublic: false, isMegagroup: false, requestNeeded: false, isVerified: verified, isScam: scam, isFake: fake, canRefulfillSubscription: false)
    }

    private func invite(_ flags: ExternalJoiningChatState.Invite.Flags, title: String = "Builders", about: String? = nil, count: Int32 = 120, participants: [EnginePeer]? = nil) -> ExternalJoiningChatState.Invite {
        .init(flags: flags, title: title, about: about, photoRepresentation: nil, participantsCount: count, participants: participants, nameColor: nil,
              subscriptionPricing: nil, subscriptionFormId: nil, verification: nil)
    }

    private func user(_ id: Int64, _ first: String?, _ last: String? = nil, phone: String? = nil) -> EnginePeer {
        .user(TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: first, lastName: last, username: nil, phone: phone, photo: [], botInfo: nil,
                           restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                           profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }

    private func fields(_ value: Value?) -> [String: Value] {
        if case let .record(record)? = value { return record.dictionary }
        return [:]
    }

    func testTheScreenStateSaysWhetherTheInviteIsAGroupAChannelOrABroadcast() {
        let group = InviteJoinScreens.state(invite(flags()))
        XCTAssertEqual([group["channel"], group["broadcast"]], [.bool(false), .bool(false)])
        let supergroup = InviteJoinScreens.state(invite(flags(channel: true)))
        XCTAssertEqual([supergroup["channel"], supergroup["broadcast"]], [.bool(true), .bool(false)])
        let broadcast = InviteJoinScreens.state(invite(flags(channel: true, broadcast: true)))
        XCTAssertEqual([broadcast["channel"], broadcast["broadcast"]], [.bool(true), .bool(true)])
    }

    func testTheStateCarriesTheTitleTheAboutTextAndTheMemberCount() {
        let described = InviteJoinScreens.state(invite(flags(), title: "Builders", about: "We build", count: 1500))
        XCTAssertEqual(described["name"], .string("Builders"))
        XCTAssertEqual(described["about"], .string("We build"))
        XCTAssertEqual(described["participants"], .int(1500))
        XCTAssertEqual(fields(described["preview"])["count"], .int(1500))
        XCTAssertEqual(InviteJoinScreens.state(invite(flags()))["about"], .null)
    }

    func testScamFakeAndVerifiedBadgesAreEachTakenFromTheirOwnFlag() {
        let state = InviteJoinScreens.state(invite(flags(verified: false, scam: true, fake: false)))
        XCTAssertEqual([state["scam"], state["fake"], state["verified"]], [.bool(true), .bool(false), .bool(false)])
        let other = InviteJoinScreens.state(invite(flags(verified: true, scam: false, fake: true)))
        XCTAssertEqual([other["scam"], other["fake"], other["verified"]], [.bool(false), .bool(true), .bool(true)])
    }

    func testAnInviteWithoutMembersHasNoMemberStrip() {
        XCTAssertEqual(fields(InviteJoinScreens.state(invite(flags()))["preview"])["participants"], .null)
        XCTAssertEqual(fields(InviteJoinScreens.state(invite(flags(), participants: []))["preview"])["participants"], .list([]))
        XCTAssertEqual(fields(InviteJoinScreens.state(invite(flags()))["preview"])["avatarColors"]?.asList?.count, 2)
    }

    func testEachMemberKeepsItsKindAndNameForTheDocument() {
        let members: [EnginePeer] = [user(7, "Ann", "Lee"), user(8, nil, nil, phone: "+1555")]
        let state = InviteJoinScreens.state(invite(flags(), participants: members))
        let strip = fields(state["preview"])["participants"]?.asList ?? []
        XCTAssertEqual(strip.count, 2)
        XCTAssertEqual(fields(strip[0])["kind"], .string("user"))
        XCTAssertEqual(fields(strip[0])["firstName"], .string("Ann"))
        XCTAssertEqual(fields(strip[1])["firstName"], .null)
        XCTAssertEqual(fields(strip[1])["phone"], .string("+1555"))
        XCTAssertNotEqual(fields(strip[0])["avatar"], fields(strip[1])["avatar"])
        XCTAssertEqual(fields(strip[0])["avatar"], .string(LoomPeerAvatars.name(members[0].id)))
    }

    func testTheNativeAvatarsListTheGroupFirstAndThenTheMembersInOrder() throws {
        let members: [EnginePeer] = [user(7, "Ann"), user(8, "Bob")]
        let native = InviteJoinScreens.native(invite(flags(), title: "Builders", count: 42, participants: members))
        let peers = try XCTUnwrap(native["avatarPeers"] as? [Peer])
        XCTAssertEqual(peers.count, 3)
        let group = try XCTUnwrap(peers[0] as? TelegramGroup)
        XCTAssertEqual(group.title, "Builders")
        XCTAssertEqual(group.participantCount, 42)
        XCTAssertEqual(peers.dropFirst().map(\.id), members.map(\.id))
        XCTAssertEqual((InviteJoinScreens.native(invite(flags()))["avatarPeers"] as? [Peer])?.count, 1)
    }
}
