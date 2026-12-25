import Foundation
import IsolatedProcess
import LoomAppsCore
import LoomUI

/// The surface of a Loom app that has a window on Linux. The process has no display: it draws into memory, sends the finished pictures to
/// Telegram in bands of rows over the channel, and takes pointer, key, text, size and scale from Telegram's window.
final class PictureLoomAppHostSurface: LoomAppHostSurface {
    static let framesPerSecond = 30.0
    private static let quietTicks = 30

    private weak var host: LoomAppHost?
    private let channel: LoomAppChannel
    private let source: LoomAppPictureSource
    private var spec: LoomAppWindowSpec?
    private var timer: Timer?
    private var isOpen: Bool { timer != nil }
    private var dirty = true
    private var quiet = 0
    private var last: Data?
    let isContained = true
    let drawsPictures = true

    init(channel: LoomAppChannel, source: LoomAppPictureSource) {
        self.channel = channel
        self.source = source
    }

    var contentBoundsSize: CGSize? { spec.map { CGSize(width: $0.width, height: $0.height) } }

    func attach(_ host: LoomAppHost) { self.host = host }

    func openWindow(title: String, size: CGSize, minSize: CGSize, dark: Bool) {
        source.open(size: spec.map { CGSize(width: $0.width, height: $0.height) } ?? size)
        let timer = Timer(timeInterval: 1 / Self.framesPerSecond, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func setApplicationIcon(_ data: Data, expectedWidth: Int, expectedHeight: Int) {}
    func applyAppearance(dark: Bool) { if isOpen { dirty = true } }

    func show(_ view: LoomView) {
        guard isOpen else { return }
        source.attach(view)
        dirty = true
    }

    func showNotice(_ view: LoomView) {
        guard isOpen else { return }
        source.attach(view)
        dirty = true
    }

    func windowChanged(_ spec: LoomAppWindowSpec) {
        self.spec = spec
        source.resize(to: CGSize(width: spec.width, height: spec.height))
        last = nil
        dirty = true
    }

    func input(_ input: LoomAppInput) {
        source.deliver(input)
        dirty = true
    }

    func terminate() {
        timer?.invalidate()
        host?.willTerminate()
        IsolatedProgram.exit(0)
    }

    private func tick() {
        guard let spec else { return }
        if !dirty {
            quiet += 1
            // an app that does not change is looked at five times a second, not thirty
            guard quiet >= Self.quietTicks / 6 else { return }
        }
        quiet = 0
        dirty = false
        guard let rendered = source.picture(scale: spec.scale), rendered.width == spec.pixelWidth, rendered.height == spec.pixelHeight,
              rendered.pixels != last,
              let frames = LoomAppPictureBands.frames(epoch: spec.epoch, width: rendered.width, height: rendered.height, pixels: rendered.pixels) else { return }
        last = rendered.pixels
        for frame in frames where !channel.send(frame) { return }
    }
}
