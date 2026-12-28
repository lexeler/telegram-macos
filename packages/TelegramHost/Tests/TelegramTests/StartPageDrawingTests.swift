#if os(Linux) || os(Windows)
import Foundation
import XCTest
@testable import TelegramStart

final class StartPageDrawingTests: XCTestCase {
    func testTheProgramKeepsSwiftPagesUnlessTheVariableIsSet() {
        let name = "TG_RUST_UI_PAGES", usual = ProcessInfo.processInfo.environment[name]
        defer { set(name, usual) }
        for (given, kept) in [(nil, "0"), ("0", "0"), ("1", "1")] as [(String?, String)] {
            set(name, given)
            TelegramStart.keepSwiftPagesUnlessChosen()
            XCTAssertEqual(ProcessInfo.processInfo.environment[name], kept)
        }
    }

    private func set(_ name: String, _ value: String?) {
        #if os(Linux)
        if let value { setenv(name, value, 1) } else { unsetenv(name) }
        #else
        _ = _putenv_s(name, value ?? "")
        #endif
    }
}
#endif
