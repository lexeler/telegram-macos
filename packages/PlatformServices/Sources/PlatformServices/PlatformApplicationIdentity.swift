import Foundation

public protocol PlatformApplicationIdentity: AnyObject {
    var deviceModelName: String { get }
    func relaunchAfterExit() throws
}

public protocol PlatformAccentSource: AnyObject {
    var platformAccentColor: PlatformDeviceRGBA? { get }
}

public extension Platform {
    static func installApplicationIdentity(_ identity: PlatformApplicationIdentity?) {
        HeadlessApplication.identity = identity
    }
}
