import Foundation
import PlatformServices
import VoiceRecording

public func trimOpusFile(_ path: String, to outputPath: String, start: Double, end: Double) -> Bool {
    guard let codec = Platform.current.voiceCodec else { return false }
    return trimVoice(path, to: outputPath, start: start, end: end, codec: codec)
}
