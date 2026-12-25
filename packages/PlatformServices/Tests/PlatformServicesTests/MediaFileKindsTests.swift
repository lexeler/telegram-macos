import PlatformServices
import XCTest

final class MediaFileKindsTests: XCTestCase {
    func testAnEndingNamesOneKind() {
        let lists = [MediaFileKinds.photoExtensions, MediaFileKinds.filmExtensions, MediaFileKinds.soundExtensions]
        let all = lists.flatMap { $0 }
        XCTAssertEqual(Set(all).count, all.count)
        XCTAssertTrue(Set(MediaFileKinds.filmExtensionsSentAsMedia).isSubset(of: MediaFileKinds.filmExtensions))
        XCTAssertTrue(Set(["mp4", "mov", "webm", "mkv", "avi"]).isSubset(of: MediaFileKinds.filmExtensions))
    }

    func testOnlyMpeg4AndQuickTimeFilmsAreSentAsMedia() {
        for type in ["video/mp4", "video/mov", "video/quicktime", "video/m4v"] {
            XCTAssertTrue(MediaFileKinds.isSentAsFilm(mimeType: type), type)
        }
        for type in ["video/webm", "video/mkv", "video/avi", "video/x-msvideo", "audio/mp4"] {
            XCTAssertFalse(MediaFileKinds.isSentAsFilm(mimeType: type), type)
        }
        XCTAssertTrue(MediaFileKinds.isShownAsFilm(mimeType: "video/quicktime"))
        XCTAssertTrue(MediaFileKinds.isShownAsFilm(mimeType: "video/x-msvideo"))
    }
}
