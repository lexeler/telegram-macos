#if !canImport(MacVideoPixels)
import Foundation
import PlatformServices

public final class MediaDecodeVideoMedia: PlatformVideoMedia {
    private let client: MediaDecodeClient
    private let contents: MediaDecodeEditingSource

    public init(client: MediaDecodeClient = .shared) { (self.client, contents) = (client, MediaDecodeEditingSource(client: client)) }

    public func sizeAndDuration(path: String) -> (size: CGSize, duration: Double)? {
        guard let film = contents.contents(of: URL(fileURLWithPath: path)), let picture = film.picture else { return nil }
        let shown = picture.transform.transform(NSSize(width: picture.size.width, height: picture.size.height))
        return (CGSize(width: abs(shown.width), height: abs(shown.height)), film.duration.seconds)
    }

    public func previewImage(path: String, pathExtension _: String, maximumSize: CGSize, seconds: Double,
                             openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformImage? {
        guard let cursor = open(path, openByteSource) else { return nil }
        if seconds > 0 {
            guard let time = PlatformVideoTime(seconds: seconds, timescale: MediaDecodeEditingSource.timescale), cursor.seek(to: time) else { return nil }
        }
        guard case let .next(shot) = cursor.read() else { return nil }
        return Self.image(shot.frame, cursor.info, maximumSize: maximumSize)
    }

    public func makeFrameReader(path: String, pathExtension _: String, targetFps: Int,
                                openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformVideoFrameReader? {
        guard targetFps > 0, let cursor = open(path, openByteSource), cursor.info.durationSeconds > 0 else { return nil }
        return MediaDecodeVideoFrameReader(cursor, targetFps: targetFps)
    }

    public func makeFrameWriter(url _: URL, size _: CGSize, fps _: Int) -> PlatformVideoFrameWriter? { nil }

    public func image(fromSampleBuffer sampleBuffer: AnyObject) -> PlatformImage? {
        guard case let .video(surface)? = (sampleBuffer as? MediaDecodeSampleBuffer)?.content else { return nil }
        return surface.image
    }

    fileprivate static func image(_ frame: MediaDecodeVideoFrame, _ info: MediaDecodeInfo, maximumSize: CGSize) -> PlatformImage? {
        let unlimited = CGFloat(MediaDecodeLimits.maximumSide)
        let limit = maximumSize.width > 0 && maximumSize.height > 0 ? maximumSize : CGSize(width: unlimited, height: unlimited)
        let upright = info.sampleAspectRatio == 1 && info.rotationRadians == 0 && info.displayMatrix.map { ($0.a, $0.b, $0.c, $0.d) == (1, 0, 0, 1) } ?? true
        if upright, let surface = frame.pixels.native, CGFloat(surface.width) <= limit.width, CGFloat(surface.height) <= limit.height { return surface.image }
        return frame.image(info: info, maximumSize: limit)
    }

    private func open(_ path: String, _ openByteSource: (() -> PlatformVideoByteSource?)?) -> MediaDecodeCursor? {
        let input: MediaDecodeInputSource, size: Int64, identity: String
        if let openByteSource {
            guard let source = openByteSource() else { return nil }
            (input, size, identity) = (MediaDecodeByteInput(source), source.size, "bytes:\(source.size):\(path)")
        } else {
            guard let file = MediaDecodeFile(path: path) else { return nil }
            (input, size, identity) = (MediaDecodeFileInput(file), file.size, file.key)
        }
        return MediaDecodeWaiter.value {
            self.client.open(input: input, size: size, identity: identity, audio: false, hardware: false, prefetchVideo: true, completion: $0)
        }.map(MediaDecodeCursor.init)
    }
}

private final class MediaDecodeByteInput: MediaDecodeInputSource {
    private let source: PlatformVideoByteSource
    private let queue = DispatchQueue(label: "org.telegram.MediaDecode.byte-input", qos: .userInitiated)

    init(_ source: PlatformVideoByteSource) { self.source = source }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        queue.async { [source] in
            guard offset >= 0, offset <= source.size, count > 0, count <= MediaDecodeNeed.maximumBytes else { return reply(nil) }
            let length = Int(min(Int64(count), source.size - offset))
            guard length > 0 else { return reply(Data()) }
            reply(source.read(offset, length).flatMap { $0.count <= length ? $0 : nil })
        }
    }
}

private final class MediaDecodeVideoFrameReader: PlatformVideoFrameReader {
    let frameCount: Int
    private let cursor: MediaDecodeCursor
    private let rate: Double
    private let targetFps: Int
    private var position = -1
    private var current: PlatformImage?

    init(_ cursor: MediaDecodeCursor, targetFps: Int) {
        (self.cursor, self.targetFps) = (cursor, targetFps)
        rate = cursor.info.frameRate > 0 ? cursor.info.frameRate : Double(targetFps)
        frameCount = max(1, Int(min(cursor.info.durationSeconds * Double(targetFps), Double(Int32.max))))
    }

    func image(at index: Int) -> PlatformImage? {
        let target = Int(Double(index) * rate / Double(targetFps))
        if target < position {
            guard let start = PlatformVideoTime(ticks: 0, timescale: 1), cursor.seek(to: start) else { return nil }
            position = -1
        }
        var latest: MediaDecodeVideoFrame?
        while position < target, case let .next(shot) = cursor.read() {
            (position, latest) = (position + 1, shot.frame)
        }
        if let latest { current = MediaDecodeVideoMedia.image(latest, cursor.info, maximumSize: .zero) }
        return current
    }
}
#endif
