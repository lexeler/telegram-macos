import Foundation
import InputDataUI
import InputTextView
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import XCTest
@testable import ChatCore
@testable import ChatInputPanel
@testable import ChatUI
@testable import MediaRecorder

extension ChatHistoryMediaModeTests {
    func testReleasingAwayFromTheButtonDiscardsUntilTheRecordingIsLocked() throws {
        try recording { stage, counts in
            try stage.point(at: 160)
            stage.release()
            XCTAssertTrue(stage.recorder.isCancelled)
            XCTAssertEqual(counts().sent, 0)
            XCTAssertEqual(counts().cleared, 1)
        }
        try recording { stage, counts in
            try stage.point(at: 160)
            stage.panel.dragged(dx: 0, dy: 60)
            XCTAssertFalse(stage.recorder.isCancelled)
            stage.panel.dragged(dx: 0, dy: 120)
            stage.settle()
            stage.release()
            XCTAssertFalse(stage.recorder.isCancelled, "a locked recording survives the release")
            XCTAssertEqual(counts().sent, 0)
        }
    }
}
