import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxApplicationIdentityTests: XCTestCase {
    private func relaunch(_ change: (inout LinuxRelaunch.System) -> Void = { _ in }) -> LinuxRelaunch {
        var system = LinuxRelaunch.System()
        system.environment = [:]
        system.arguments = ["-profile", "two words", "$HOME; ls"]
        system.executable = { "/opt/app/Telegram" }
        system.exists = { _ in false }
        system.isExecutable = { ["/opt/app/Telegram", "/usr/bin/flock", "/home/u/Telegram.AppImage"].contains($0) }
        change(&system)
        return LinuxRelaunch(system)
    }

    func testAPlainBinaryIsStartedAgainWithItsArgumentsAndNoShell() throws {
        XCTAssertEqual(try relaunch().command(lockPath: "/run/l"), ["/usr/bin/flock", "--no-fork", "/run/l", "/opt/app/Telegram", "-profile", "two words", "$HOME; ls"])
    }

    func testAnAppImageIsStartedAsTheImageOnlyForItsOwnProgram() throws {
        let image = relaunch {
            $0.environment = ["APPIMAGE": "/home/u/Telegram.AppImage", "APPDIR": "/tmp/.mount_a"]
            $0.executable = { "/tmp/.mount_a/usr/bin/Telegram" }
        }
        XCTAssertEqual(try image.program(), "/home/u/Telegram.AppImage")
        let insideAnother = relaunch { $0.environment = ["APPIMAGE": "/home/u/Telegram.AppImage", "APPDIR": "/tmp/.mount_a"] }
        XCTAssertEqual(try insideAnother.program(), "/opt/app/Telegram")
    }

    func testAnAppImageIsStartedWithoutTheFolderThatGoesAway() {
        let image = relaunch { $0.environment = ["APPIMAGE": "/home/u/Telegram.AppImage", "APPDIR": "/tmp/.mount_a", "OWD": "/home/u", "LD_LIBRARY_PATH": "/tmp/.mount_a/usr/lib:/opt/lib:/tmp/.mount_a", "LANG": "C"] }
        let kept = image.environment(for: "/home/u/Telegram.AppImage")
        XCTAssertEqual(kept["LD_LIBRARY_PATH"], "/opt/lib")
        XCTAssertEqual(kept["LANG"], "C")
        XCTAssertEqual(image.directory(for: "/home/u/Telegram.AppImage", current: "/tmp/.mount_a/usr"), "/home/u")
        XCTAssertEqual(image.directory(for: "/home/u/Telegram.AppImage", current: "/srv"), "/srv")
        XCTAssertEqual(image.environment(for: "/opt/app/Telegram")["LD_LIBRARY_PATH"], "/tmp/.mount_a/usr/lib:/opt/lib:/tmp/.mount_a")
        XCTAssertEqual(image.directory(for: "/opt/app/Telegram", current: "/tmp/.mount_a/usr"), "/tmp/.mount_a/usr")
    }

    func testAReplacedProgramIsStartedFromItsPath() throws {
        XCTAssertEqual(try relaunch { $0.executable = { "/opt/app/Telegram (deleted)" } }.program(), "/opt/app/Telegram")
    }

    func testWhatCannotBeStartedAgainIsAnError() {
        let failures: [(LinuxRelaunch, LinuxRelaunchError)] = [
            (relaunch { $0.exists = { $0 == "/.flatpak-info" } }, .flatpak),
            (relaunch { $0.executable = { nil } }, .unknownProgram),
            (relaunch { $0.executable = { "/opt/gone (deleted)" } }, .unknownProgram),
            (relaunch { $0.isExecutable = { $0 == "/opt/app/Telegram" } }, .noWaiter),
        ]
        for (relaunch, expected) in failures {
            XCTAssertThrowsError(try relaunch.command(lockPath: "/run/l")) { XCTAssertEqual($0 as? LinuxRelaunchError, expected) }
        }
        XCTAssertThrowsError(try failures[0].0.schedule()) { XCTAssertEqual($0 as? LinuxRelaunchError, .flatpak) }
    }

    func testAnInstalledIdentityAnswersForEveryPlatformAndReadsTheNameOnce() throws {
        defer { Platform.installApplicationIdentity(nil) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("identity-\(UUID().uuidString)")
        let model = root.appendingPathComponent("proc/device-tree/model")
        try FileManager.default.createDirectory(at: model.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("First board".utf8).write(to: model)
        let earlier = Platform.headless().application
        let identity = LinuxApplicationIdentity(computer: LinuxComputerName(root: root, userNames: []), relaunch: relaunch { $0.exists = { _ in true } })
        Platform.installApplicationIdentity(identity)
        XCTAssertEqual(earlier.deviceModelName, "First board")
        try Data("Second board".utf8).write(to: model)
        XCTAssertEqual(Platform.headless().application.deviceModelName, "First board")
        XCTAssertThrowsError(try earlier.relaunchAfterExit()) { XCTAssertEqual($0 as? LinuxRelaunchError, .flatpak) }
    }
}
