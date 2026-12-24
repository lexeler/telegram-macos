import Foundation
import XCTest
@testable import ChatExport

private final class Session {}

final class RunningExportTests: XCTestCase {
    func testSecondExportIsRefusedWhileOneRuns() {
        let running = RunningExport()
        let first = Session()
        XCTAssertTrue(running.claim(first))
        XCTAssertFalse(running.claim(Session()))
        XCTAssertTrue(running.session === first)
    }

    func testRunningExportStaysAliveWithoutOtherOwners() {
        let running = RunningExport()
        weak var session: Session?
        do {
            let created = Session()
            session = created
            XCTAssertTrue(running.claim(created))
        }
        XCTAssertNotNil(session)
    }

    func testFinishedExportFreesTheSlot() {
        let running = RunningExport()
        let first = Session()
        XCTAssertTrue(running.claim(first))
        running.release(first)
        XCTAssertNil(running.session)
        XCTAssertTrue(running.claim(Session()))
    }

    func testFinishingAnotherSessionKeepsTheRunningOne() {
        let running = RunningExport()
        let first = Session()
        XCTAssertTrue(running.claim(first))
        running.release(Session())
        XCTAssertTrue(running.session === first)
    }

    func testPreparationHoldsTheSlotUntilTheExportStarts() {
        let running = RunningExport()
        let preparation = RunningExport.Preparation()
        XCTAssertTrue(running.claim(preparation))
        XCTAssertFalse(running.claim(RunningExport.Preparation()))
        running.release(RunningExport.Preparation())
        XCTAssertTrue(running.session === preparation)
        running.release(preparation)
        let started = Session()
        XCTAssertTrue(running.claim(started))
        running.release(preparation)
        XCTAssertTrue(running.session === started)
    }
}
