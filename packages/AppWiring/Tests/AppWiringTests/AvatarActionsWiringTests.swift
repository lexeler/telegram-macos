import AppWiring
import AvatarEditorUI
import LoomCore
import SettingsUI
import SwiftSignalKit
import TelegramContext
import XCTest

final class AvatarActionsWiringTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.settingsSelectVideoAvatar)
        AppActions.unregister(.settingsShowAvatarConstructor)
        super.tearDown()
    }

    func testAppHooksRegisterTheActionsOfTheProfilePhoto() {
        AppActions.unregister(.settingsSelectVideoAvatar)
        AppActions.unregister(.settingsShowAvatarConstructor)
        XCTAssertFalse(AppActions.isRegistered(.settingsSelectVideoAvatar))
        XCTAssertFalse(AppActions.isRegistered(.settingsShowAvatarConstructor))

        AppHooks.install(account: { nil })
        XCTAssertTrue(AppActions.isRegistered(.settingsSelectVideoAvatar))
        XCTAssertTrue(AppActions.isRegistered(.settingsShowAvatarConstructor))
    }

    func testTheStatesOfAVideoAvatarReachTheSettingsPageInOrder() {
        let states: [VideoAvatarGeneratorState] = [.start(thumb: "/missing/thumb.jpg"), .progress(0.5), .complete(thumb: "/missing/thumb.jpg", video: "/missing/film.mp4", keyFrame: 1.5), .error]
        var received: [SettingsAvatarVideoState] = []
        let done = expectation(description: "all states")
        let subscription = (settingsAvatarVideoImages(Signal<VideoAvatarGeneratorState, NoError> { subscriber in
            states.forEach(subscriber.putNext)
            subscriber.putCompletion()
            return EmptyDisposable
        })).start(next: { received.append($0.0) }, completed: { done.fulfill() })
        wait(for: [done], timeout: 30)
        subscription.dispose()
        XCTAssertEqual(received, [.start(thumb: "/missing/thumb.jpg"), .progress(0.5), .complete(thumb: "/missing/thumb.jpg", video: "/missing/film.mp4", keyFrame: 1.5), .error])
    }
}
