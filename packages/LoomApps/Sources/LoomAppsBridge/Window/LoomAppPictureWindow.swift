import Foundation
import LoomAppsCore
import LoomCore
import LoomNavigation
import LoomUI

/// Telegram's window for a Loom app on Linux: it shows the pictures that the app's process has sent and gives back what the user does in
/// it, as pointer, wheel, key, text, size and scale. The window is any `LoomViewWindow`; Telegram passes a `PortableWindow`, a test passes
/// one that is not on a screen.
public final class LoomAppPictureWindow: LoomAppWindowPresenter {
    private static let monitored: Set<LoomEventKind> = [.primaryDown, .primaryDragged, .primaryUp, .secondaryDown, .secondaryDragged, .secondaryUp,
                                                         .otherDown, .otherDragged, .otherUp, .moved, .exited, .scroll, .keyDown, .keyUp]
    private static let keyNames: [UInt16: String] = {
        var names: [UInt16: String] = [:]
        for name in LoomAppInput.keyNames where name != "menu" { LoomKeyNames.code(of: name).map { names[$0] = name } }
        return names
    }()

    public let window: LoomViewWindow
    var shownImage: LoomPixelImage? { layer.contents as? LoomPixelImage }
    public var onInput: ((LoomAppInput) -> Void)?
    public var onResize: ((Int, Int, Int) -> Void)?
    public var onClose: (() -> Void)?
    private let layer = SimpleLayer(frame: .zero)
    private let content: LoomLayerView
    private var monitor: LoomEventMonitor?
    private var observation: NSObjectProtocol?
    private var lastReported = (width: 0, height: 0, scale: 0)

    public var scale: Int { max(1, min(2, Int(window.backingScaleFactor.rounded()))) }

    public init(window: LoomViewWindow, request: LoomAppWindowRequest) {
        self.window = window
        window.title = request.title
        window.root.frame.size = CGSize(width: request.width, height: request.height)
        layer.frame = window.root.bounds
        layer.contentsGravity = .resize
        content = LoomLayerView(layer)
        content.frame = window.root.bounds
        content.autoresizingMask = [.width, .height]
        content.isEventLess = true
        window.root.addSubview(content)
        lastReported = (request.width, request.height, scale)
        observation = NotificationCenter.default.addObserver(forName: LoomHostView.frameDidChangeNotification, object: window.root, queue: nil) { [weak self] _ in self?.sizeChanged() }
        monitor = LoomView.input.monitor(Self.monitored) { [weak self] event in self?.consume(event) ?? false }
    }

    deinit { close() }

    public func show(_ picture: LoomAppPicture) {
        guard let image = LoomPixelImage(width: picture.pixelWidth, height: picture.pixelHeight, bytesPerRow: picture.pixelWidth * 4, pixels: [UInt8](picture.pixels)) else { return }
        layer.contentsScale = CGFloat(picture.spec.scale)
        layer.contents = image
    }

    public func setDark(_ dark: Bool) {}

    public func close() {
        monitor?.cancel()
        monitor = nil
        if let observation { NotificationCenter.default.removeObserver(observation) }
        observation = nil
        onInput = nil
        onResize = nil
    }

    /// The host calls this when the user closes the window.
    public func userClosed() { onClose?() }

    /// The window's size or scale may have changed; the session is told only when the size in whole points or the scale really is another.
    public func sizeChanged() {
        let size = window.root.bounds.size
        let now = (width: Int(size.width.rounded()), height: Int(size.height.rounded()), scale: scale)
        guard now.width > 0, now.height > 0, now != lastReported else { return }
        lastReported = now
        onResize?(now.width, now.height, now.scale)
    }

    private func isOurs(_ event: LoomInputEvent) -> Bool {
        switch event.eventKind {
        case .keyDown, .keyUp: return window.isKeyWindow && window.isVisible
        default: return event.eventWindow.map { ($0 as AnyObject) === window } ?? false
        }
    }

    func consume(_ event: LoomInputEvent) -> Bool {
        guard onInput != nil, isOurs(event), let input = Self.input(from: event) else { return false }
        for each in input { onInput?(each) }
        return true
    }

    static func modifiers(_ flags: LoomModifierFlags) -> Int {
        (flags.contains(.shift) ? 1 : 0) | (flags.contains(.control) ? 2 : 0) | (flags.contains(.option) ? 4 : 0) | (flags.contains(.command) ? 8 : 0)
    }

    static func input(from event: LoomInputEvent) -> [LoomAppInput]? {
        let mods = modifiers(event.eventModifiers), point = event.locationInWindow
        func pointer(_ kind: LoomAppInput.Kind, button: Int = 0) -> LoomAppInput {
            var input = LoomAppInput(kind)
            (input.x, input.y, input.button, input.clicks, input.modifiers) = (Double(point.x), Double(point.y), button, max(1, min(3, event.clickCount)), mods)
            return input
        }
        switch event.eventKind {
        case .primaryDown: return [pointer(.down)]
        case .secondaryDown: return [pointer(.down, button: 1)]
        case .otherDown: return [pointer(.down, button: 2)]
        case .primaryUp: return [pointer(.up)]
        case .secondaryUp: return [pointer(.up, button: 1)]
        case .otherUp: return [pointer(.up, button: 2)]
        case .moved, .primaryDragged, .secondaryDragged, .otherDragged: return [pointer(.move)]
        case .exited: return [pointer(.leave)]
        case .scroll:
            var input = LoomAppInput(.wheel)
            (input.x, input.y, input.dx, input.dy, input.precise) = (Double(point.x), Double(point.y), Double(event.scrollingDeltaX), Double(event.scrollingDeltaY), event.hasPreciseScrollingDeltas)
            return [input]
        case .keyDown, .keyUp:
            let down = event.eventKind == .keyDown
            var inputs: [LoomAppInput] = []
            let shortcut = !event.eventModifiers.isDisjoint(with: [.control, .command, .option])
            if down, !shortcut, let text = event.characters, !text.isEmpty, text.count <= LoomAppInput.maximumTextCharacters,
               !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || (0xF700...0xF8FF).contains($0.value) }) {
                var input = LoomAppInput(.text)
                input.text = text
                return [input]
            }
            if let name = keyNames[event.keyCode] {
                var input = LoomAppInput(down ? .key : .keyUp)
                (input.key, input.modifiers) = (name, mods)
                inputs.append(input)
            }
            return inputs.isEmpty ? nil : inputs
        default:
            return nil
        }
    }
}
