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
    func testAShortPressSendsOnceAndTheClosedRecorderHearsNothing() throws {
        try recording { stage, counts in
            try stage.point(at: 0)
            stage.recorder.levels.putNext(0)
            stage.settle()
            XCTAssertEqual(stage.level, 0)
            stage.recorder.levels.putNext(2)
            stage.settle()
            XCTAssertEqual(stage.level, 2)
            for _ in 0 ..< 2 {
                try stage.point(at: 0)
                stage.release()
            }
            XCTAssertEqual(counts().sent, 1)
            XCTAssertEqual(stage.recorder.stops, 1)
            stage.panel.animateOut {}
            stage.recorder.levels.putNext(4)
            stage.settle()
            XCTAssertEqual(stage.level, 2, "no microphone level reaches a dismissed recorder")
            stage.release()
            XCTAssertEqual(counts().sent, 1)
        }
    }
}
