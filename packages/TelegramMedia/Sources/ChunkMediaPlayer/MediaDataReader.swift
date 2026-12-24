import Foundation
import MediaDecodeXPC

public enum MediaDataReaderReadSampleBufferResult {
    case frame(MediaDecodeSampleBuffer)
    case waitingForMoreData
    case endOfStream
    case error
}

public protocol MediaDataReader: AnyObject {
    var hasVideo: Bool { get }
    var hasAudio: Bool { get }
    var videoRotationAngle: Double { get }

    func readSampleBuffer() -> MediaDataReaderReadSampleBufferResult
}
