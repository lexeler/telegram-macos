import Foundation

open class CallVideo {
    public struct VideoMetrics: Equatable {
        public var resolution: CGSize
        public var rotationAngle: Float
        public var followsDeviceOrientation: Bool
        public var sourceId: Int
        public var mirrorDirection: CallVideoFrame.MirrorDirection

        public init(resolution: CGSize, rotationAngle: Float, followsDeviceOrientation: Bool, sourceId: Int, mirrorDirection: CallVideoFrame.MirrorDirection = []) {
            (self.resolution, self.rotationAngle, self.followsDeviceOrientation, self.sourceId, self.mirrorDirection) = (resolution, rotationAngle, followsDeviceOrientation, sourceId, mirrorDirection)
        }

        public static func == (lhs: VideoMetrics, rhs: VideoMetrics) -> Bool { CallWindowGeometry.same(lhs.resolution, rhs.resolution) && (lhs.rotationAngle, lhs.followsDeviceOrientation, lhs.sourceId) == (rhs.rotationAngle, rhs.followsDeviceOrientation, rhs.sourceId) && lhs.mirrorDirection == rhs.mirrorDirection }

        public var turns: Int { (Int((rotationAngle / (.pi / 2)).rounded()) + (mirrorDirection.contains(.vertical) ? 2 : 0)) % 4 }

        public var isMirrored: Bool { mirrorDirection == .horizontal || mirrorDirection == .vertical }

        public var displayResolution: CGSize {
            if self.rotationAngle == Float.pi * 0.5 || self.rotationAngle == Float.pi * 3.0 / 2.0 {
                return CGSize(width: self.resolution.height, height: self.resolution.width)
            }
            return self.resolution
        }
    }

    public var videoMetricsDidUpdate: ((VideoMetrics?) -> Void)?
    open var isPaused = false

    public var videoMetrics: VideoMetrics? {
        didSet { if oldValue != videoMetrics { videoMetricsDidUpdate?(videoMetrics) } }
    }

    public init() {}
}

public extension CallVideoFrame {
    var metrics: CallVideo.VideoMetrics {
        CallVideo.VideoMetrics(resolution: resolution, rotationAngle: rotationAngle, followsDeviceOrientation: followsDeviceOrientation, sourceId: sourceId, mirrorDirection: mirrorDirection)
    }
}

/// Which frames a call video asks for: one frame to have something to show, then frames only while it is on screen.
public struct CallVideoPlayback {
    public var received = false

    public init() {}

    public func wantsFrames(shown: Bool) -> Bool { !received || shown }
}

public enum CallVideoTuning {
    public static let isOptimized: Bool = !ProcessInfo.processInfo.arguments.contains("-CallVideoLegacy")
}
