import Foundation

public final class PortableMediaPlayers {
    private static let lock = NSLock()
    private static var current: PortableMediaPlayers?
    static var installed: PortableMediaPlayers? { lock.withLock { current } }

    public static func install(_ players: PortableMediaPlayers?) { lock.withLock { current = players } }

    private let decoder: PlatformMediaDecoding
    private let makeSurface: () -> PlatformVideoSurface

    public init(decoder: PlatformMediaDecoding, makeSurface: @escaping () -> PlatformVideoSurface) { (self.decoder, self.makeSurface) = (decoder, makeSurface) }

    func player() -> PlatformMediaPlayer { PortableMediaPlayer(surface: makeSurface(), decoder: decoder) }
    func loop(_ url: URL, _ range: PlatformMediaRange?) -> PlatformLoopingVideoPlayer { PortableLoopingVideoPlayer(url: url, range: range, surface: makeSurface(), decoder: decoder) }
}
