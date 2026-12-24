import Foundation
import PlatformServices
import XCTest

final class PlatformVoiceServicesTests: XCTestCase {
    private final class Codec: VoiceCodec {
        func encoder(into file: VoiceFile) -> VoiceEncoder? { nil }
        func encoder(continuing file: VoiceFile) -> VoiceEncoder? { nil }
        func decoder(path: String) -> VoiceDecoder? { nil }
    }

    private final class Catalog: PlatformAssetCatalog {
        func data(named name: String) -> Data? { name == "known" ? Data([1, 2, 3]) : nil }
    }

    func testTheHeadlessPlatformHasNoVoiceCodecUntilAHostGivesOne() {
        XCTAssertNil(Platform.headless().voiceCodec)
        let codec = Codec()
        XCTAssertTrue(Platform.headless(voiceCodec: codec).voiceCodec as? Codec === codec)
    }

    func testTheHeadlessPlatformHasNoAssetCatalog() {
        XCTAssertNil(Platform.headless().assetCatalog)
        XCTAssertEqual(Catalog().data(named: "known"), Data([1, 2, 3]))
        XCTAssertNil(Catalog().data(named: "missing"))
    }

    func testAVoiceFileKeepsEveryChunkOnDiskAndReplacesItAsAWhole() throws {
        let path = NSTemporaryDirectory() + "voice-file-" + UUID().uuidString + ".ogg"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let file = VoiceFile(path: path)
        file.append(Data([1, 2]))
        file.append(Data([3]))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data([1, 2, 3]))
        XCTAssertTrue(file.replace(with: Data([9])))
        XCTAssertEqual(file.data, Data([9]))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data([9]))
    }
}
