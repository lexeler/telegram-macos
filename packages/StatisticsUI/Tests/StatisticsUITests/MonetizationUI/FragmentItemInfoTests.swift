import Foundation
import XCTest
import LoomCore
import Postbox
import TelegramCore
@testable import StatisticsUI

final class FragmentItemInfoTests: XCTestCase {
    private func peer(_ first: String, _ last: String) -> EnginePeer {
        EnginePeer(TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42)), accessHash: nil, firstName: first, lastName: last,
                                username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                                nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }

    private func data(phone: Bool, owned: Bool, name: (String, String) = ("Maya", "Cohen")) -> FragmentItemInfoScreenInitialData {
        let backdrop = TelegramShareThemeBackdrop(id: 1, name: "Sea", centerColor: Int32(bitPattern: 0xff102030), edgeColor: Int32(bitPattern: 0x80aabbcc),
                                                  patternColor: 7, textColor: 0)
        let subject = phone ? "88812345678" : "maya"
        let info = TelegramCollectibleItemInfo(subject: phone ? .phoneNumber(subject) : .username(subject), purchaseDate: 1668945600, currency: "USD",
                                               currencyAmount: 1_234_500, cryptoCurrency: "TON", cryptoCurrencyAmount: 12_500_000_000, url: "https://fragment.com/x",
                                               isBotAllowed: false, backdrop: owned ? backdrop : nil, assignedToPeerId: nil, ownerAddress: owned ? "maya.ton" : nil,
                                               isAssignedToMyWallet: false)
        return FragmentItemInfoScreenInitialData(peer: owned ? peer(name.0, name.1) : nil, isPhone: phone, subject: subject, collectibleItemInfo: info)
    }

    private func fields(_ value: Value?) throws -> [String: Value] {
        let record: LoomRecord? = if case let .record(record)? = value { record } else { nil }
        return Dictionary(uniqueKeysWithValues: try XCTUnwrap(record).map { ($0.key, $0.value) })
    }

    func testAUsernameWithAnOwnerCarriesItsPeerAndItsColoursWithoutAlpha() throws {
        let state = data(phone: false, owned: true).screenState
        XCTAssertEqual(state["peerId"], .string(String(peer("Maya", "Cohen").id.toInt64())))
        let item = try fields(state["item"])
        XCTAssertEqual(item["kind"], "username")
        XCTAssertEqual(item["subject"], "maya")
        XCTAssertEqual(item["usernameColors"], ["#102030", "#AABBCC", "#000007"])
        XCTAssertEqual(item["ownerAddress"], "maya.ton")
        XCTAssertEqual(item["cryptoAmount"], 12_500_000_000)
        XCTAssertEqual(item["amount"], 1_234_500)
        XCTAssertEqual(item["purchaseDate"], 1668945600)
    }

    func testAPhoneNumberWithoutAPeerHasNoPeerIdColoursOrOwner() throws {
        let state = data(phone: true, owned: false).screenState
        XCTAssertEqual(state["peerId"], "")
        let item = try fields(state["item"])
        XCTAssertEqual(item["kind"], "phoneNumber")
        XCTAssertEqual(item["subject"], "88812345678")
        XCTAssertEqual(item["usernameColors"], .null)
        XCTAssertEqual(item["ownerAddress"], .null)
    }

    func testUsernameDetailsFormatBothPricesAndKeepARightToLeftName() throws {
        let fields = try fields(data(phone: false, owned: true, name: ("מאיה", "כהן")).usernameDetails)
        XCTAssertEqual(fields["peerTitle"], "מאיה כהן")
        XCTAssertEqual(fields["subject"], "maya")
        XCTAssertEqual(fields["crypto"], "12.5")
        XCTAssertEqual(fields["fiat"], "$12,345")
        XCTAssertEqual(try self.fields(data(phone: false, owned: false).usernameDetails)["peerTitle"], .null)
    }

    func testTheStateHasEveryFieldThatTheSheetsSampleHas() throws {
        var mock = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { mock.deleteLastPathComponent() }
        mock.appendPathComponent("Sources/StatisticsUI/Loom/fragment.collectible.mock.json")
        let sample = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: mock)) as? [String: Any])
        let slots = try XCTUnwrap(sample["state"] as? [String: Any])
        let state = data(phone: false, owned: true).screenState
        XCTAssertEqual(Set(slots.keys), Set(state.keys))
        let item = try fields(state["item"])
        XCTAssertEqual(Set(try XCTUnwrap(slots["item"] as? [String: Any]).keys).subtracting(item.keys), [])
    }
}
