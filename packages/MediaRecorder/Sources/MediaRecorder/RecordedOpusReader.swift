import PlatformServices

public final class RecordedOpusReader {
    private let decoder: VoiceDecoder
    private var bytes: [UInt8] = []

    public init?(path: String) {
        guard let decoder = Platform.current.voiceCodec?.decoder(path: path) else { return nil }
        self.decoder = decoder
    }

    public func read(_ samples: inout [Int16]) -> Int {
        if bytes.count != samples.count * 2 { bytes = [UInt8](repeating: 0, count: samples.count * 2) }
        let count = decoder.read(into: &bytes, samples: samples.count)
        for index in 0 ..< max(0, min(count, samples.count)) {
            samples[index] = Int16(bitPattern: UInt16(bytes[2 * index]) | UInt16(bytes[2 * index + 1]) << 8)
        }
        return count
    }
}
