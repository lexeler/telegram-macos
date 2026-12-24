import Foundation

public enum BuiltinWallpaper {
    public static let file = "builtin-wallpaper-svg"
    public static let size = CGSize(width: 400, height: 800)
    public static let colors: [UInt32] = [0xdbddbb, 0x6ba587, 0xd5d88d, 0x88b884]
    public static let intensity: Int32 = 50

    public static func darkness(over ink: Float) -> Float { 1 - ink * (1 - ink * (1 - Float(intensity) / 100)) }
}
