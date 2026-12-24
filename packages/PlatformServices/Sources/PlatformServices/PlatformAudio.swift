import Foundation

public struct PlatformPCMFormat: Equatable {
    public let sampleRate: Int
    public let channels: Int

    public init(sampleRate: Int, channels: Int) {
        self.sampleRate = sampleRate
        self.channels = channels
    }

    public var bytesPerFrame: Int { channels * MemoryLayout<Int16>.size }
}

public protocol PlatformPCMSource: AnyObject {
    func render(into bytes: inout [UInt8], count: Int) -> Int
}

public protocol PlatformMediaClock: AnyObject {
    var seconds: Double { get }
    var rate: Double { get }
    var nativeClock: AnyObject { get }
    @discardableResult func setRate(_ rate: Double) -> Bool
    func setTime(_ seconds: Double)
    @discardableResult func setRate(_ rate: Double, anchoredAt seconds: Double) -> Bool
    var effectiveRate: Double { get }
    var currentTime: (value: Int64, timescale: Int32)? { get }
    func ticks(timescale: Int32) -> Int64?
    func addTimer(_ timer: DispatchSource) -> Bool
    func fire(_ timer: DispatchSource, at seconds: Double) -> Bool
    func removeTimer(_ timer: DispatchSource)
}

public extension PlatformMediaClock {
    var effectiveRate: Double { rate }

    var currentTime: (value: Int64, timescale: Int32)? {
        let scaled = (seconds * 1_000_000).rounded(.towardZero)
        return scaled.isFinite ? Int64(exactly: scaled).map { ($0, 1_000_000) } : nil
    }

    func ticks(timescale: Int32) -> Int64? {
        let scaled = (seconds * Double(timescale)).rounded(.towardZero)
        return scaled.isFinite ? Int64(exactly: scaled) : nil
    }

    func addTimer(_ timer: DispatchSource) -> Bool { false }
    func fire(_ timer: DispatchSource, at seconds: Double) -> Bool { false }
    func removeTimer(_ timer: DispatchSource) {}
}

public protocol PlatformPCMOutput: AnyObject {
    var isRunning: Bool { get }
    func start() -> Bool
    func stop()
    func close()
    func setSpeed(_ speed: Double)
    func setVolume(_ gain: Float)
    func reset(_ reposition: () -> Void)
}

public extension PlatformPCMOutput {
    func reset(_ reposition: () -> Void) {
        reposition()
    }
}

public protocol PlatformAudio: AnyObject {
    func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput?
    func makeOutputClock() -> PlatformMediaClock
    func makeHostClock() -> PlatformMediaClock
    func clock(wrapping nativeClock: AnyObject) -> PlatformMediaClock?
    func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation?
}

public extension PlatformAudio {
    func clock(wrapping nativeClock: AnyObject) -> PlatformMediaClock? { nativeClock as? PlatformMediaClock }
}
