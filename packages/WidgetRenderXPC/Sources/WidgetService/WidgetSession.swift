import Foundation
import LoomAssetCore
import LoomAssetWire
import PlatformServices
import WidgetRenderContract
import WidgetRenderCore

/// One widget of the app: its messages go to the renderer, and what the renderer paints goes back as frames.
final class WidgetSession: WidgetRenderServiceXPC {
    private let client: WidgetRenderClientChannel
    private let end: () -> Void
    private var renderer: WidgetRenderer?
    private var stage: WidgetRenderStageLayout?
    private var slots = WidgetFrameSlots()
    private var startup = WidgetRenderStartupGate()
    private var pacing = WidgetFramePacing(now: ProcessInfo.processInfo.systemUptime)
    private var settings = WidgetRenderSettings()
    private var state = WidgetRenderState()
    private var sizes = 0
    private var isVisible = true
    private var isDestroyed = false
    private var timer: Int?
    private var due = Double.infinity

    init(client: WidgetRenderClientChannel, end: @escaping () -> Void) { (self.client, self.end) = (client, end) }

    /// Runs `body` on the renderer's thread and shows what came of it. A failure closes the channel, and the app then ends the widget.
    private func perform(_ body: @escaping (WidgetSession, WidgetRenderer) throws -> Void) {
        WidgetThread.shared.async { [weak self] in
            guard let self, !isDestroyed, let renderer else { return }
            do {
                try body(self, renderer)
                deliver(from: renderer)
                try frame()
            } catch {
                client.diag("render-service", detail: "the widget was refused")
                finish()
                end()
            }
        }
    }

    func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void) {
        guard theme.utf8.count <= 64, let settings = try? JSONDecoder().decode(WidgetRenderSettings.self, from: settings) else { return reply("invalid widget settings") }
        WidgetThread.shared.async { [weak self] in
            guard let self, !isDestroyed, renderer == nil else { return reply("the widget render session is closed or already open") }
            guard WidgetRenderLimits.acceptsSize(width: width, height: 1, scale: scale), let renderer = WidgetRenderer(width: width, scale: scale, isDark: theme == "dark") else {
                return reply("invalid widget size")
            }
            (self.renderer, self.settings) = (renderer, settings)
            stage = WidgetRenderStageLayout(width: width, height: 1, scale: scale)
            slots.reset(count: WidgetRenderLimits.initialSlots)
            reply(nil)
        }
    }

    func prewarm(width _: Double, scale _: Double) {}
    func load() {}

    func send(_ json: String) {
        guard json.utf8.count <= WidgetRenderLimits.maxMessageBytes else { return }
        perform { session, renderer in
            session.startup.receive(json)
            try renderer.receive(json)
        }
    }

    func setTheme(_ theme: String) {
        guard theme.utf8.count <= 64 else { return }
        perform { try $1.setDark(theme == "dark") }
    }

    func setVisible(_ visible: Bool) {
        perform { session, _ in
            session.isVisible = visible
            if visible {
                session.pacing.shown(now: ProcessInfo.processInfo.systemUptime)
                session.slots.invalidate()
            }
        }
    }

    func setSize(width: Double, height: Double, scale: Double) {
        guard WidgetRenderLimits.acceptsSize(width: width, height: height, scale: scale) else { return }
        perform { session, renderer in
            let previous = session.stage
            _ = session.stage?.resize(width: width, height: height, scale: scale)
            if previous?.width != session.stage?.width { try renderer.setWidth(width) }
            session.stageChanged(from: previous)
        }
    }

    func setViewport(top: Double, height: Double) {
        guard WidgetRenderLimits.acceptsViewport(top: top, height: height) else { return }
        perform { session, _ in
            let previous = session.stage
            _ = session.stage?.setViewport(top: top, height: height)
            session.stageChanged(from: previous)
        }
    }

    private func stageChanged(from previous: WidgetRenderStageLayout?) {
        guard let stage, let previous, stage != previous else { return }
        if stage.pixelSize != previous.pixelSize {
            slots.reset(count: WidgetRenderLimits.initialSlots)
            client.reset()
            pacing.surfacesReplaced()
        }
        slots.invalidate()
    }

    func update(settings: Data) {
        guard settings.count <= WidgetRenderLimits.maxMessageBytes, let settings = try? JSONDecoder().decode(WidgetRenderSettings.self, from: settings) else { return }
        perform { session, _ in
            if WidgetColorMatrix(settings.colorMatrix) != WidgetColorMatrix(session.settings.colorMatrix) { session.slots.invalidate() }
            session.settings = settings
        }
    }

    func input(_ event: Data) {
        guard let input = WidgetRenderWire.decodeInput(event), input.isValid else { return }
        perform { session, renderer in
            session.pacing.receiveInput(now: ProcessInfo.processInfo.systemUptime)
            let flags = PlatformModifierFlags(rawValue: input.modifiers)
            let modifiers: Int32 = [(PlatformModifierFlags.option, 1), (.control, 2), (.command, 4), (.shift, 8)].reduce(0) { flags.contains($1.0) ? $0 | $1.1 : $0 }
            func pointer(_ action: WidgetRenderer.Pointer) throws { try renderer.pointer(action, x: input.x, y: input.y, modifiers: modifiers) }
            switch input.kind {
            case .down: try pointer(.down)
            case .drag: try pointer(.drag)
            case .up: try pointer(.up)
            case .move: try pointer(.move)
            case .exit: try pointer(.exit)
            // The app counts a scroll as the Mac does: positive is to the left and up.
            case .scroll: try renderer.wheel(x: input.x, y: input.y, dx: -input.deltaX, dy: -input.deltaY, modifiers: modifiers)
            }
            if [.down, .drag, .up].contains(input.kind) { session.report(renderer) }
        }
    }

    func ask(_ request: Data, reply: @escaping (Data) -> Void) {
        guard request.count <= WidgetRenderLimits.maxMessageBytes, let ask = try? JSONDecoder().decode(WidgetRemoteAsk.self, from: request), ask.call == .clearSelection else {
            return reply(Self.encode(WidgetRemoteAnswer(ok: false)))
        }
        perform { session, renderer in
            renderer.clearSelection()
            session.report(renderer)
            reply(Self.encode(WidgetRemoteAnswer(ok: true)))
        }
    }

    func shown(frame: Int) { perform { session, _ in session.slots.acknowledge(frame) } }
    func destroy() { WidgetThread.shared.async { self.finish() } }

    private func finish() {
        isDestroyed = true
        timer.map(WidgetThread.shared.cancel)
        (timer, renderer) = (nil, nil)
    }

    private static func encode<T: Encodable>(_ value: T) -> Data { (try? JSONEncoder().encode(value)).flatMap(prepare) ?? Data() }

    private static func prepare(_ json: Data) -> Data? {
        let limits = LoomAssetValuePayload.Limits.widgetRenderMessage
        return (try? LoomAssetJSONParser.parse(json, limits: limits, requiresRecord: false)).flatMap { try? LoomAssetValuePayload.encode($0, limits: limits) }
    }

    /// Hands on the renderer's messages; the state goes ahead of the size it belongs to.
    private func deliver(from renderer: WidgetRenderer) {
        while let json = renderer.nextMessage() {
            let limits = LoomAssetValuePayload.Limits.widgetRenderMessage
            guard json.count <= limits.inputBytes, let value = try? LoomAssetJSONParser.parse(json, limits: limits, requiresRecord: true),
                  case let .record(fields) = value, case let .string(type)? = fields["type"], let payload = try? LoomAssetValuePayload.encode(value, limits: limits) else { continue }
            if type == "size" { sizes += 1 }
            client.preparedMessage(payload, sourceBytes: json.count)
        }
    }

    private func report(_ renderer: WidgetRenderer) {
        let selection = renderer.selection
        let state = WidgetRenderState(hasSelection: selection != nil, selectedText: selection).bounded
        guard state != self.state else { return }
        self.state = state
        client.state(Self.encode(state))
    }

    /// One frame when it is time for it, and the next look when it is not.
    private func frame() throws {
        guard !startup.waitsForContent, let renderer, let stage, isVisible || !pacing.produced else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if case let .wait(until) = pacing.step(now: now, displayRate: settings.frameRate, isPrepared: true) { return look(at: until) }
        if renderer.secondsToTick <= 0 {
            try renderer.tick()
            deliver(from: renderer)
        }
        switch slots.decide(changed: renderer.isDirty, available: slots.free { _ in false }) {
        case .unchanged: pacing.unblocked()
        case .blocked:
            // The app has not shown the last frames yet; it says so when it has.
            guard pacing.blocked(now: now, slots: slots.count), slots.grow() != nil else { return }
            return look(at: now)
        case let .draw(slot):
            let size = stage.pixelSize
            guard size.width > 0, size.height > 0, size.width * size.height * 4 <= WidgetFramePicture.maximumBytes else {
                return client.diag("render-service", detail: "the widget is too large for a frame")
            }
            guard let pixels = renderer.paint(width: size.width, height: size.height, top: stage.top * stage.scale, scale: stage.scale),
                  let picture = WidgetFramePicture(number: slots.rendered + 1, slot: slot, width: stage.width, height: stage.height, top: stage.top, sizes: sizes,
                                                   pixelWidth: size.width, pixelHeight: size.height, pixels: colored(pixels)) else { throw WidgetRenderer.Failure() }
            _ = slots.send(slot)
            client.picture(picture)
            pacing.frameProduced()
            pacing.rendered(now: now)
        }
        look(at: now + renderer.secondsToTick)
    }

    /// The pixels in the colors of the app's theme.
    private func colored(_ pixels: Data) -> Data {
        guard let matrix = WidgetColorMatrix(settings.colorMatrix) else { return pixels }
        var bytes = [UInt8](pixels)
        matrix.rows.multiply(bgra: &bytes)
        return Data(bytes)
    }

    private func look(at time: Double) {
        let now = ProcessInfo.processInfo.systemUptime, next = max(now + WidgetFramePacing.retryDelay, time)
        guard next.isFinite, timer == nil || next < due else { return }
        timer.map(WidgetThread.shared.cancel)
        due = next
        timer = WidgetThread.shared.schedule(at: next) { [weak self] in
            self?.timer = nil
            self?.perform { _, _ in }
        }
    }
}
