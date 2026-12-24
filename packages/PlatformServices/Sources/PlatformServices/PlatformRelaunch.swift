import Foundation

public protocol PlatformRelaunching: AnyObject {
    func relaunchAfterExit() throws
}

public protocol PlatformAccentSource: AnyObject {
    var platformAccentColor: PlatformDeviceRGBA? { get }
}

public extension Platform {
    static func installRelaunch(_ relaunch: PlatformRelaunching?) {
        HeadlessApplication.relaunch = relaunch
    }
}
