import Foundation
import LoomCore

/// What Telegram has agreed with a windowed app about its picture: the window's size in points and the scale.
/// Telegram sends it as a `window` frame, again for every resize or scale change, with a number that goes up each time (the epoch).
public struct LoomAppWindowSpec: Equatable {
    public static let scales = 1...2

    public let epoch: Int
    public let width: Int
    public let height: Int
    public let scale: Int

    public init?(epoch: Int, width: Int, height: Int, scale: Int) {
        guard epoch >= 1, LoomAppManifest.widths.contains(width), LoomAppManifest.heights.contains(height), Self.scales.contains(scale) else { return nil }
        self.epoch = epoch
        self.width = width
        self.height = height
        self.scale = scale
    }

    public init?(_ frame: LoomAppFrame) {
        guard frame.message == .window, let epoch = frame.exactInt("epoch"), let width = frame.exactInt("width"), let height = frame.exactInt("height"), let scale = frame.exactInt("scale") else { return nil }
        self.init(epoch: epoch, width: width, height: height, scale: scale)
    }

    public var pixelWidth: Int { width * scale }
    public var pixelHeight: Int { height * scale }
    public var pixelBytes: Int { pixelWidth * pixelHeight * 4 }

    public var frame: LoomAppFrame {
        LoomAppFrame(.window, ["epoch": .int(epoch), "width": .int(width), "height": .int(height), "scale": .int(scale)])
    }
}

/// A whole picture of the app's view: premultiplied BGRA, rows without padding.
public struct LoomAppPicture: Equatable {
    public let spec: LoomAppWindowSpec
    public let pixels: Data

    public var pixelWidth: Int { spec.pixelWidth }
    public var pixelHeight: Int { spec.pixelHeight }
}

public enum LoomAppPictureViolation: Error, Equatable {
    case notAPicture
    case malformed
    case notAgreed
    case futureEpoch
    case wrongSize
    case wrongLength
    case outOfOrder
    case tooFast
}

/// One picture of the app, cut into bands of rows for the channel.
public enum LoomAppPictureBands {
    public static let maximumBandBytes = 1 << 20

    public static func frames(epoch: Int, width: Int, height: Int, pixels: Data) -> [LoomAppFrame]? {
        guard width > 0, height > 0, width * height * 4 == pixels.count, width * 4 <= maximumBandBytes else { return nil }
        let rowsPerBand = max(1, maximumBandBytes / (width * 4))
        var frames: [LoomAppFrame] = []
        var y = 0
        while y < height {
            let rows = min(rowsPerBand, height - y)
            let start = pixels.startIndex + y * width * 4
            frames.append(LoomAppFrame(.picture, ["epoch": .int(epoch), "width": .int(width), "height": .int(height), "y": .int(y), "rows": .int(rows)],
                                       blob: pixels.subdata(in: start..<(start + rows * width * 4))))
            y += rows
        }
        return frames
    }
}

/// Puts the bands that an app sends back together, and checks every one of them. The app is not trusted: a band that does not fit
/// the size Telegram agreed, arrives out of order, has a blob of the wrong length or comes too fast is a violation, and the caller ends the app.
public final class LoomAppPictureAssembler {
    public static let maximumPicturesPerSecond = 60
    public static let maximumBytesPerSecond = 256 << 20

    public private(set) var spec: LoomAppWindowSpec?
    private let now: () -> TimeInterval
    private var buffer = Data()
    private var received = 0
    private var windowStart: TimeInterval = -.infinity
    private var picturesInWindow = 0
    private var bytesInWindow = 0

    public init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    /// The size is agreed again: what has arrived of a picture before is dropped.
    public func agree(_ spec: LoomAppWindowSpec) {
        self.spec = spec
        buffer = Data()
        received = 0
    }

    /// The whole picture once its last band has arrived, nil for a band that completes nothing or is out of date.
    public func accept(_ frame: LoomAppFrame) throws -> LoomAppPicture? {
        guard frame.message == .picture else { throw LoomAppPictureViolation.notAPicture }
        guard let epoch = frame.exactInt("epoch"), let width = frame.exactInt("width"), let height = frame.exactInt("height"), let y = frame.exactInt("y"), let rows = frame.exactInt("rows") else {
            throw LoomAppPictureViolation.malformed
        }
        try count(frame.blob.count, startsPicture: y == 0)
        guard let spec else { throw LoomAppPictureViolation.notAgreed }
        if epoch < spec.epoch { return nil }
        guard epoch == spec.epoch else { throw LoomAppPictureViolation.futureEpoch }
        guard width == spec.pixelWidth, height == spec.pixelHeight else { throw LoomAppPictureViolation.wrongSize }
        guard y >= 0, rows >= 1, rows <= height - y, frame.blob.count == rows * width * 4, frame.blob.count <= LoomAppPictureBands.maximumBandBytes else {
            throw LoomAppPictureViolation.wrongLength
        }
        guard y == received else { throw LoomAppPictureViolation.outOfOrder }
        if y == 0 { buffer = Data(capacity: spec.pixelBytes) }
        buffer.append(frame.blob)
        received += rows
        guard received == height else { return nil }
        let picture = LoomAppPicture(spec: spec, pixels: buffer)
        buffer = Data()
        received = 0
        return picture
    }

    private func count(_ bytes: Int, startsPicture: Bool) throws {
        let time = now()
        if time - windowStart >= 1 || time < windowStart {
            (windowStart, picturesInWindow, bytesInWindow) = (time, 0, 0)
        }
        bytesInWindow += bytes
        if startsPicture { picturesInWindow += 1 }
        guard picturesInWindow <= Self.maximumPicturesPerSecond, bytesInWindow <= Self.maximumBytesPerSecond else { throw LoomAppPictureViolation.tooFast }
    }
}
