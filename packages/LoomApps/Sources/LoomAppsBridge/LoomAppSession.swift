import Foundation
import LoomAppsCore
import LoomCore
import LoomTelegramAPI

public final class LoomAppSession {
    public enum Phase: Equatable {
        case starting
        case running
        case ended(String)
    }

    public static let reloadInterval: TimeInterval = 0.5
    public static let stopGrace: TimeInterval = 2
    public static let maximumLog = 64
    /// How long a windowed app may take to send a whole picture of the size that was agreed last; an app that does not is ended.
    public static var pictureDeadline: TimeInterval = 20

    public let id: String
    public private(set) var manifest: LoomAppManifest
    public private(set) var phase: Phase = .starting
    public private(set) var log: [String] = []
    public private(set) var lastDiagnostic: LoomAppCompileFailure?
    public private(set) var documentsSent = 0
    public var processIdentifier: Int32 { process?.processIdentifier ?? 0 }
    public var onEnd: ((LoomAppSession) -> Void)?
    public var onLog: ((LoomAppSession, String) -> Void)?

    private let store: LoomAppStore
    private let hooks: LoomAppsHooks
    private let helper: URL
    private let extraArguments: [String]
    private let policy: LoomAppPolicy
    private let compileQueue = DispatchQueue(label: "loomapps.compile", qos: .userInitiated)
    private var process: LoomAppProcess?
    private var channel: LoomAppChannel?
    private var subscriptions: [Int: () -> Void] = [:]
    private var calls: [Int: LoomCallToken] = [:]
    private var broker: TelegramWriteBroker?
    private var confirmer: TelegramWriteConfirmer?
    private var stamp: String?
    private var reloadTimer: Timer?
    private var compileGeneration = 0
    private var probes: [([String: Value]) -> Void] = []
    private var presenter: LoomAppWindowPresenter?
    private let assembler = LoomAppPictureAssembler()
    private var windowEpoch = 0
    private var pictureWatch: Timer?

    init(manifest: LoomAppManifest, approved: Set<String>, store: LoomAppStore, hooks: LoomAppsHooks, helper: URL, extraArguments: [String] = []) {
        self.id = manifest.id
        self.manifest = manifest
        self.store = store
        self.hooks = hooks
        self.helper = helper
        self.extraArguments = extraArguments
        self.policy = LoomAppPolicy(manifest: manifest, approved: approved)
    }

    public var grants: Set<String> { policy.grants }
    /// The app draws in its own process and Telegram shows its pictures in a window of its own.
    public var showsWindow: Bool { hooks.openWindow != nil }

    func start() throws {
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw LoomAppStoreError("helper_missing", "Telegram Apps is missing from this build.")
        }
        let process = try LoomAppProcess(helper: helper, arguments: ["--app", id] + (showsWindow ? ["--window"] : []) + extraArguments, label: "loomapps.session." + id) { [weak self] reason in
            DispatchQueue.main.async { self?.ended(reason) }
        }
        let channel = process.channel
        channel.onFrame = { [weak self] frame in self?.handle(frame) }
        channel.onEnd = { [weak self] reason in
            guard let self, reason != .closed else { return }
            self.record("channel ended: \(reason)")
            self.terminate()
        }
        self.process = process
        self.channel = channel
        channel.start()
        record("started pid \(process.processIdentifier)")
    }

    public func stop() {
        guard case .ended = phase else {
            channel?.send(LoomAppFrame(.quit))
            channel?.close()
            let process = self.process
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.stopGrace) {
                if process?.isRunning == true { process?.terminate() }
            }
            return
        }
    }

    public func reload() {
        guard phase == .running else { return }
        stamp = store.stamp(id)
        let source: String
        do {
            source = try store.source(id)
        } catch {
            return diagnose(LoomAppCompileFailure(message: error.localizedDescription))
        }
        compileGeneration += 1
        let generation = compileGeneration
        let compile = hooks.compile
        let sourceID = "app:" + id + "/main.loom"
        compileQueue.async { [weak self] in
            let result = compile(source, sourceID)
            DispatchQueue.main.async {
                guard let self, generation == self.compileGeneration, self.phase == .running else { return }
                switch result {
                case let .success(bytes):
                    self.lastDiagnostic = nil
                    self.documentsSent += 1
                    self.channel?.send(LoomAppFrame(.document, ["version": .int(self.documentsSent)], blob: bytes))
                case let .failure(failure):
                    self.diagnose(failure)
                }
            }
        }
    }

    public func setDark(_ dark: Bool) {
        presenter?.setDark(dark)
        channel?.send(LoomAppFrame(.theme, ["dark": .bool(dark)]))
    }

    public func probe(options: [String: Value] = [:], _ completion: @escaping ([String: Value]) -> Void) {
        guard phase == .running, let channel, probes.count < 4 else { return completion([:]) }
        probes.append(completion)
        channel.send(LoomAppFrame(.probe, options))
    }

    func tap(_ elementID: String) {
        channel?.send(LoomAppFrame(.tap, ["id": .string(elementID)]))
    }

    private func diagnose(_ failure: LoomAppCompileFailure) {
        lastDiagnostic = failure
        record(failure.text)
        channel?.send(LoomAppFrame(.diagnostic, ["message": .string(failure.text)]))
    }

    func handle(_ frame: LoomAppFrame) {
        guard !frame.message.fromTelegram else {
            record("unexpected \(frame.message.rawValue) from the app")
            return terminate()
        }
        switch frame.message {
        case .ready:
            guard phase == .starting else { return }
            guard process?.isContained == true else {
                record("the app is not in a protected process")
                return terminate()
            }
            phase = .running
            var fields: [String: Value] = [
                "app": .string(id), "title": .string(manifest.title),
                "width": .int(manifest.width), "height": .int(manifest.height),
                "grants": .list(policy.grants.sorted().map(Value.string)),
                "dark": .bool(hooks.isDark()),
            ]
            if showsWindow {
                guard openWindow() else { return terminate() }
                fields["window"] = .bool(true)
            }
            channel?.send(LoomAppFrame(.hello, fields, blob: store.icon(id) ?? Data()))
            if showsWindow { agreeOnWindow(width: manifest.width, height: manifest.height, scale: presenter?.scale ?? 1) }
            reload()
            startWatching()
        case .subscribe:
            subscribe(frame)
        case .unsubscribe:
            if let sub = frame.int("sub") { subscriptions.removeValue(forKey: sub)?() }
        case .call:
            call(frame)
        case .cancel:
            if let id = frame.int("call") { calls.removeValue(forKey: id)?.cancel() }
        case .probeResult:
            guard !probes.isEmpty else { return }
            probes.removeFirst()(frame.fields)
        case .picture:
            picture(frame)
        case .log:
            if let text = frame.string("text") { record("app: " + String(text.prefix(512))) }
        default:
            break
        }
    }

    private func subscribe(_ frame: LoomAppFrame) {
        guard phase == .running, let sub = frame.int("sub"), subscriptions[sub] == nil, let name = frame.string("name") else { return }
        let arguments = frame.list("args") ?? []
        guard subscriptions.count < LoomAppPolicy.maximumSubscriptions else {
            record("refused \(name): too many reads")
            return complete(sub)
        }
        switch policy.subscribe(name, arguments: arguments) {
        case let .deny(reason):
            record("refused \(name): \(reason)")
            complete(sub)
        case let .allow(.read(source)):
            guard let backend = hooks.readBackend(), let validated = TelegramReadArguments(validating: source, values: arguments) else {
                return complete(sub)
            }
            var finished = false
            subscriptions[sub] = {}
            let cancel = backend.start(source, arguments: validated, emit: { [weak self] value in
                DispatchQueue.main.async { self?.emit(sub, value) }
            }, complete: { [weak self] in
                DispatchQueue.main.async {
                    finished = true
                    self?.completeIfActive(sub)
                }
            })
            if finished || subscriptions[sub] == nil {
                cancel()
            } else {
                subscriptions[sub] = cancel
            }
        case .allow:
            complete(sub)
        }
    }

    private func emit(_ sub: Int, _ value: Value) {
        guard subscriptions[sub] != nil, let channel else { return }
        guard channel.send(LoomAppFrame(.emit, ["sub": .int(sub), "value": value])) else {
            record("dropped a read result that is too large")
            subscriptions.removeValue(forKey: sub)?()
            return complete(sub)
        }
    }

    private func completeIfActive(_ sub: Int) {
        guard subscriptions.removeValue(forKey: sub) != nil else { return }
        complete(sub)
    }

    private func complete(_ sub: Int) {
        channel?.send(LoomAppFrame(.complete, ["sub": .int(sub)]))
    }

    private func call(_ frame: LoomAppFrame) {
        guard phase == .running, let callID = frame.int("call"), let name = frame.string("name") else { return }
        let arguments = frame.list("args") ?? []
        guard calls[callID] == nil, calls.count < LoomAppPolicy.maximumPendingCalls else {
            return reply(callID, ok: false, TelegramAPIError(.rateLimited, operation: name).value)
        }
        switch policy.call(name, arguments: arguments) {
        case let .deny(reason):
            record("refused \(name): \(reason)")
            reply(callID, ok: false, TelegramAPIError(reason == "permissionDenied" ? .permissionDenied : .invalidArguments, operation: name).value)
        case .allow(.openChat):
            let peer = arguments[0].asString ?? ""
            let message = arguments.count > 1 ? arguments[1].asString : nil
            reply(callID, ok: true, .bool(hooks.openChat(peer, message)))
        case let .allow(.write(operation)):
            let token = LoomCallToken { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, self.calls.removeValue(forKey: callID) != nil else { return }
                    switch result {
                    case let .success(value): self.reply(callID, ok: true, value)
                    case let .failure(error): self.reply(callID, ok: false, error.value)
                    }
                }
            }
            calls[callID] = token
            let call = LoomCall(trust: .user, token: token, send: { _, _ in })
            writeBroker().invoke(operation, values: arguments, trust: .user, grants: policy.readPermissions, call: call)
        case .allow(.read):
            reply(callID, ok: false, TelegramAPIError(.invalidArguments, operation: name).value)
        }
    }

    private func writeBroker() -> TelegramWriteBroker {
        if let broker { return broker }
        let confirmer = hooks.confirmer(manifest)
        self.confirmer = confirmer
        let broker = TelegramWriteBroker(pluginId: "app." + id, pluginName: manifest.title, backend: hooks.writeBackend(),
                                         confirmer: confirmer, isPeerVisible: hooks.isPeerVisible)
        self.broker = broker
        return broker
    }

    private func reply(_ callID: Int, ok: Bool, _ value: Value) {
        channel?.send(LoomAppFrame(.reply, ["call": .int(callID), "ok": .bool(ok), "value": value]))
    }

    private func openWindow() -> Bool {
        guard let open = hooks.openWindow, let presenter = open(LoomAppWindowRequest(manifest: manifest, dark: hooks.isDark())) else {
            record("no window for the app")
            return false
        }
        self.presenter = presenter
        presenter.onInput = { [weak self] input in
            guard let self, self.phase == .running, self.windowEpoch > 0 else { return }
            self.channel?.send(input.frame)
        }
        presenter.onResize = { [weak self] width, height, scale in
            let widths = LoomAppManifest.widths, heights = LoomAppManifest.heights
            self?.agreeOnWindow(width: min(max(width, widths.lowerBound), widths.upperBound), height: min(max(height, heights.lowerBound), heights.upperBound),
                                scale: min(max(scale, LoomAppWindowSpec.scales.lowerBound), LoomAppWindowSpec.scales.upperBound))
        }
        presenter.onClose = { [weak self] in self?.stop() }
        return true
    }

    /// Tells the app the size of its window, with a new epoch: pictures of an earlier size are dropped from now on.
    private func agreeOnWindow(width: Int, height: Int, scale: Int) {
        guard phase == .running, let spec = LoomAppWindowSpec(epoch: windowEpoch + 1, width: width, height: height, scale: scale) else { return }
        if let current = assembler.spec, current.width == width, current.height == height, current.scale == scale { return }
        windowEpoch = spec.epoch
        assembler.agree(spec)
        channel?.send(spec.frame)
        awaitPicture(of: spec.epoch)
    }

    private func awaitPicture(of epoch: Int) {
        pictureWatch?.invalidate()
        let timer = Timer(timeInterval: Self.pictureDeadline, repeats: false) { [weak self] _ in
            guard let self, self.windowEpoch == epoch, self.phase == .running else { return }
            self.record("the app sent no picture of the agreed size in \(Int(Self.pictureDeadline)) seconds")
            self.terminate()
        }
        RunLoop.main.add(timer, forMode: .common)
        pictureWatch = timer
    }

    private func picture(_ frame: LoomAppFrame) {
        guard phase == .running, let presenter else {
            record("unexpected picture from the app")
            return terminate()
        }
        do {
            if let picture = try assembler.accept(frame) {
                pictureWatch?.invalidate()
                pictureWatch = nil
                presenter.show(picture)
            }
        } catch {
            record("the app sent a picture that was refused: \(error)")
            terminate()
        }
    }

    private func startWatching() {
        reloadTimer?.invalidate()
        let timer = Timer(timeInterval: Self.reloadInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            let current = self.store.stamp(self.id)
            if current != self.stamp { self.reload() }
        }
        RunLoop.main.add(timer, forMode: .common)
        reloadTimer = timer
    }

    private func record(_ text: String) {
        log.append(text)
        if log.count > Self.maximumLog { log.removeFirst(log.count - Self.maximumLog) }
        onLog?(self, text)
    }

    private func terminate() {
        channel?.close()
        if process?.isRunning == true { process?.terminate() }
    }

    private func ended(_ reason: String) {
        if case .ended = phase { return }
        phase = .ended(reason)
        record(reason)
        reloadTimer?.invalidate()
        reloadTimer = nil
        pictureWatch?.invalidate()
        pictureWatch = nil
        presenter?.onClose = nil
        presenter?.close()
        presenter = nil
        let cancels = subscriptions.values
        subscriptions.removeAll()
        for cancel in cancels { cancel() }
        let pending = calls.values
        calls.removeAll()
        for token in pending { token.cancel() }
        let waiting = probes
        probes.removeAll()
        for probe in waiting { probe([:]) }
        channel?.close()
        onEnd?(self)
    }
}
