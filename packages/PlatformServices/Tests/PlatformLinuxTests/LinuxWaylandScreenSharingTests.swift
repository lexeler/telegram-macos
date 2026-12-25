import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxWaylandScreenSharingTests: XCTestCase {
    private final class Bus: PortalScreenCastBus {
        var replies: [(UInt32?) -> Void] = []
        func availableSourceTypes(reply: @escaping (UInt32?) -> Void) { replies.append(reply) }
    }

    private let bus = Bus()
    private let pipewire = LinuxWaylandScreenSharing.sourceID

    private func finishDelivery() {
        let delivered = expectation(description: "The main queue is empty")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 10)
    }

    func testTheOneFixedSourceOfTheEngineIsOfferedOnceThePortalAnswers() {
        let sharing = LinuxWaylandScreenSharing(bus: bus)
        XCTAssertEqual(sharing.sources(), [])
        bus.replies.first?(3)
        XCTAssertEqual(sharing.sources(), [PlatformShareSource(id: "desktop_capturer_pipewire", kind: .screen, title: "Screen or window", pixelWidth: 0, pixelHeight: 0)])
        XCTAssertEqual(pipewire, "desktop_capturer_pipewire")
    }

    func testAPortalThatOffersOnlyMonitorsNamesTheSourceAScreen() {
        let sharing = LinuxWaylandScreenSharing(bus: bus)
        bus.replies.first?(1 | 4)
        XCTAssertEqual(sharing.sources().map(\.title), ["Screen"])
    }

    func testNothingIsOfferedWithoutThePortalOrWithoutRealSources() {
        for answer in [nil, 0, 4] as [UInt32?] {
            let bus = Bus()
            let sharing = LinuxWaylandScreenSharing(bus: bus)
            bus.replies.first?(answer)
            XCTAssertEqual(sharing.sources(), [], "\(String(describing: answer))")
        }
    }

    func testObserversHearOfTheAnswerAndOfALaterLossOfThePortal() {
        let sharing = LinuxWaylandScreenSharing(bus: bus)
        var heard: [[String]] = []
        let observation = sharing.observeSources { heard.append($0.map(\.id)) }
        finishDelivery()
        bus.replies.first?(2)
        bus.replies.first?(2)
        finishDelivery()
        bus.replies.first?(nil)
        finishDelivery()
        XCTAssertEqual(heard, [[], [pipewire], []])
        observation.cancel()
        bus.replies.first?(1)
        finishDelivery()
        XCTAssertEqual(heard.count, 3)
    }

    func testThereIsNoLivePreviewOfTheSourceThatThePortalChooses() {
        let sharing = LinuxWaylandScreenSharing(bus: bus)
        XCTAssertNil(sharing.preview(of: pipewire, PlatformSharePreviewSettings(maximumWidth: 100, maximumHeight: 100, framesPerSecond: 5, showsCursor: false)))
    }

    func testOnlyAWaylandSessionWithItsSocketIsOne() {
        XCTAssertTrue(LinuxWaylandScreenSharing.isWaylandSession(["XDG_SESSION_TYPE": "wayland", "WAYLAND_DISPLAY": "wayland-0"]))
        XCTAssertFalse(LinuxWaylandScreenSharing.isWaylandSession(["XDG_SESSION_TYPE": "wayland"]))
        XCTAssertFalse(LinuxWaylandScreenSharing.isWaylandSession(["XDG_SESSION_TYPE": "x11", "WAYLAND_DISPLAY": "wayland-0", "DISPLAY": ":0"]))
        XCTAssertFalse(LinuxWaylandScreenSharing.isWaylandSession([:]))
    }
}
