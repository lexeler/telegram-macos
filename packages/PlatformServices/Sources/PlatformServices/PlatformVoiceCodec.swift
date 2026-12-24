import Foundation

public protocol VoiceCodec {
    func encoder(into file: VoiceFile) -> VoiceEncoder?
    func encoder(continuing file: VoiceFile) -> VoiceEncoder?
    func decoder(path: String) -> VoiceDecoder?
}

public protocol VoiceEncoder: AnyObject {
    var duration: Double { get }
    func write(_ packet: [UInt8]) -> Bool
    func finish() -> Bool
    func flush()
    func pause() -> Bool
    func resume() -> Bool
    func finishedCopy(at path: String) -> Bool
}

public protocol VoiceDecoder: AnyObject {
    func read(into buffer: inout [UInt8], samples: Int) -> Int
}
