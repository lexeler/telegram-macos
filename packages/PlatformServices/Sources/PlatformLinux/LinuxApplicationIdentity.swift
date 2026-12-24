import Foundation
import PlatformServices

public final class LinuxApplicationIdentity: PlatformApplicationIdentity {
    private let lock = NSLock()
    private let computer: LinuxComputerName
    private let relaunch: LinuxRelaunch
    private var name: String?

    public convenience init() {
        let environment = ProcessInfo.processInfo.environment
        let users = [NSUserName(), NSFullUserName(), environment["USER"], environment["LOGNAME"]].compactMap { $0 }
        self.init(computer: LinuxComputerName(root: URL(fileURLWithPath: "/"), userNames: users), relaunch: LinuxRelaunch())
    }

    init(computer: LinuxComputerName, relaunch: LinuxRelaunch) {
        self.computer = computer
        self.relaunch = relaunch
    }

    public static func install() {
        Platform.installApplicationIdentity(LinuxApplicationIdentity())
    }

    public var deviceModelName: String {
        lock.withLock {
            if let name { return name }
            let read = computer.read()
            name = read
            return read
        }
    }

    public func relaunchAfterExit() throws {
        try relaunch.schedule()
    }
}

extension PortalAppearance: PlatformAccentSource {}
