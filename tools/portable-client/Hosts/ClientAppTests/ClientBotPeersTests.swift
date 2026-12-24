@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientBotPeersTests: XCTestCase {
    private func group(_ role: TelegramGroupRole, banned: TelegramChatBannedRightsFlags = []) -> TelegramGroup {
        TelegramGroup(id: SamplePeers.id(5, Namespaces.Peer.CloudGroup), title: "Group", photo: [], participantCount: 2, role: role, membership: .Member, flags: [], defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: .max), migrationReference: nil,
                      creationDate: 0, version: 1)
    }

    private func channel(isGroup: Bool = true, name: String? = nil, flags: TelegramChannelFlags = [], rights: TelegramChatAdminRightsFlags? = nil) -> TelegramChannel {
        TelegramChannel(id: SamplePeers.id(6, Namespaces.Peer.CloudChannel), accessHash: nil, title: "Channel", username: name, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                        info: isGroup ? .group(TelegramChannelGroupInfo(flags: [])) : .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: flags, restrictionInfo: nil, adminRights: rights.map { TelegramChatAdminRights(rights: $0) },
                        bannedRights: nil, defaultBannedRights: TelegramChatBannedRights(flags: .banAddMembers, untilDate: .max), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func groups(owned: Bool = false, isPublic: Bool? = nil, isForum: Bool? = nil, addsBot: Bool = false, rights: TelegramChatAdminRightsFlags? = nil, bot: TelegramChatAdminRightsFlags? = nil) -> BotPeerRequest {
        BotPeerRequest(type: .group(.init(isCreator: owned, hasUsername: isPublic, isForum: isForum, botParticipant: addsBot, userAdminRights: rights.map { TelegramChatAdminRights(rights: $0) }, botAdminRights: bot.map { TelegramChatAdminRights(rights: $0) })), limit: 1)
    }

    private func channels(owned: Bool = false, isPublic: Bool? = nil, rights: TelegramChatAdminRightsFlags? = nil, bot: TelegramChatAdminRightsFlags? = nil) -> BotPeerRequest {
        BotPeerRequest(type: .channel(.init(isCreator: owned, hasUsername: isPublic, userAdminRights: rights.map { TelegramChatAdminRights(rights: $0) }, botAdminRights: bot.map { TelegramChatAdminRights(rights: $0) })), limit: 1)
    }

    private func check(_ request: BotPeerRequest, _ expected: [(peer: Peer, fits: Bool)], line: UInt = #line) {
        XCTAssertEqual(expected.map { request.allows($0.peer) }, expected.map(\.fits), line: line)
    }

    func testUsersAndBotsAreToldApart() {
        let person = SamplePeers.user(2), bot = SamplePeers.user(3, isBot: true), premium = SamplePeers.user(4, flags: .isPremium), deleted = SamplePeers.user(5, nil)
        func users(_ isBot: Bool?, _ isPremium: Bool? = nil) -> BotPeerRequest { BotPeerRequest(type: .user(.init(isBot: isBot, isPremium: isPremium)), limit: 1) }
        check(users(nil), [(person, true), (bot, false), (premium, true), (deleted, false), (group(.member), false)])
        check(users(true), [(person, false), (bot, true)])
        check(users(false, true), [(person, false), (premium, true)])
        check(users(false, false), [(person, true), (premium, false)])
        check(BotPeerRequest(type: .createBot(.init(suggestedName: nil, suggestedUsername: nil)), limit: 1), [(person, false), (bot, false)])
    }

    func testOnlyRightsOfTheAccountOpenAGroupOrChannel() {
        let wanted: TelegramChatAdminRightsFlags = [.canInviteUsers, .canPinMessages], admin = TelegramChatAdminRights(rights: [.canInviteUsers, .canPinMessages, .canBanUsers]), weak = TelegramChatAdminRights(rights: .canInviteUsers)
        check(groups(rights: wanted), [(group(.creator(rank: nil)), true), (group(.admin(admin, rank: nil)), true), (group(.admin(weak, rank: nil)), false), (group(.member), false),
                                       (channel(flags: .isCreator), true), (channel(rights: admin.rights), true), (channel(rights: weak.rights), false), (channel(), false), (channel(isGroup: false, rights: admin.rights), false)])
        check(channels(rights: .canPostMessages), [(channel(isGroup: false, flags: .isCreator), true), (channel(isGroup: false, rights: .canPostMessages), true), (channel(isGroup: false, rights: .canEditMessages), false), (channel(rights: .canPostMessages), false)])
        check(groups(rights: []), [(group(.member), false), (group(.admin(weak, rank: nil)), true)])
        check(groups(rights: .canBeAnonymous), [(group(.creator(rank: nil)), false), (channel(flags: .isCreator), false), (channel(flags: .isCreator, rights: .canBeAnonymous), true)])
    }

    func testNamesTopicsOwnersAndMembersAreChecked() {
        let open = channel(name: "club", flags: [.isForum]), closed = channel()
        check(groups(), [(open, true), (closed, true), (group(.member), true), (channel(flags: .isMonoforum), false)])
        check(groups(isPublic: true), [(open, true), (closed, false), (group(.member), false)])
        check(groups(isPublic: false), [(open, false), (closed, true), (group(.member), true)])
        check(groups(isForum: true), [(open, true), (closed, false), (group(.member), false)])
        check(groups(isForum: false), [(open, false), (closed, true)])
        check(groups(owned: true), [(closed, false), (channel(flags: .isCreator), true), (group(.creator(rank: nil)), true), (group(.member), false)])
        check(channels(owned: true, isPublic: true), [(channel(isGroup: false, name: "news", flags: .isCreator), true), (channel(isGroup: false, flags: .isCreator), false), (channel(isGroup: false, name: "news"), false)])
        check(groups(addsBot: true), [(group(.member), true), (group(.member, banned: .banAddMembers), false), (group(.creator(rank: nil), banned: .banAddMembers), true), (closed, false), (channel(rights: .canInviteUsers), true)])
    }

    func testRequirementsNameTheRightsThatAreChecked() {
        func names(_ request: BotPeerRequest) -> Value? { request.requirements { $1 ? $0.id : "channel." + $0.id }.fields?["adminRights"] }
        XCTAssertEqual(names(groups(rights: [.canManageTopics, .canChangeInfo, .canPostStories], bot: .canBanUsers)), ["changeInfo", "postStories", "manageTopics"])
        XCTAssertEqual(names(channels(rights: [.canPostMessages, .canInviteUsers], bot: .canBanUsers)), ["channel.postMessages", "channel.inviteUsers"])
        XCTAssertEqual(names(groups(rights: TelegramChatAdminRightsFlags.all.union(.canManageDirect)))?.asList?.count, BotPeerRequest.rights.count)
        XCTAssertEqual([groups(), groups(addsBot: true), groups(isForum: false), channels(), channels(isPublic: false)].map(\.hasRequirements), [false, false, true, false, true])
        let titles = [true, false].flatMap { isBot in [1, 2].map { BotPeerRequest(type: .user(.init(isBot: isBot, isPremium: nil)), limit: $0).title } }
        XCTAssertEqual(titles, ["ChoosePeer.Title.Bot", "ChoosePeer.Title.Bot.Multiple", "ChoosePeer.Title.User", "ChoosePeer.Title.User.Multiple"])
    }
}
