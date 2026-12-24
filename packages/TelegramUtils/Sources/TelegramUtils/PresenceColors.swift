import PlatformServices

public struct UserPresenceColors {
    public let grayTextColor: PlatformColor
    public let accentColor: PlatformColor
    public init(grayTextColor: PlatformColor, accentColor: PlatformColor) {
        self.grayTextColor = grayTextColor
        self.accentColor = accentColor
    }
}
