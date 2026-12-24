import Foundation

public struct ChatBackground: Hashable {
    public static let dayClassicColors: [UInt32] = [0xdbddbb, 0x6ba587, 0xd5d88d, 0x88b884]
    public static let usualIntensity: Int32 = 50

    public let colors: [UInt32]
    public let rotation: Int32
    public let pattern: ChatBackgroundPattern?
    public let intensity: Int32
    public let isDark: Bool

    public init(colors: [UInt32], rotation: Int32 = 0, pattern: ChatBackgroundPattern? = nil, intensity: Int32? = nil, isDark: Bool = false) {
        self.colors = colors.isEmpty ? [0] : colors.prefix(4).map { $0 & 0xffffff }
        self.rotation = rotation
        self.pattern = pattern
        self.intensity = Self.strength(intensity)
        self.isDark = isDark
    }

    static func strength(_ intensity: Int32?) -> Int32 { Int32(clamping: (intensity ?? usualIntensity).magnitude) }

    public static func isInverted(isDark: Bool, colorCount: Int) -> Bool { isDark || colorCount == 1 }

    var isTiled: Bool { colors.count > 1 }

    func shade(at coverage: Float) -> Float {
        let share = min(1, Float(intensity) / 100)
        guard Self.isInverted(isDark: isDark, colorCount: colors.count) else { return coverage * share }
        return 1 - (isTiled ? coverage * (1 - coverage * (1 - share)) : (1 - coverage) * (isDark ? share : 1))
    }

    func light(_ color: SIMD3<Float>, under shade: Float) -> SIMD3<Float> {
        color - (Self.isInverted(isDark: isDark, colorCount: colors.count) ? color : color * (1 - color)) * shade
    }
}
