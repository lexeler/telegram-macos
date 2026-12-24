import CLoomHost
import ExportArchive
import Foundation
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

extension Bundle {
    static var module = Bundle.main
}

final class ClientExport {
    private unowned let app: ClientApp
    private let account: Account
    private let pages: ClientPages
    private let staging: URL
    private let updates = MetaDisposable()
    private var state: ExportState?
    private var box: ExportPasswordBox?
    private var banner: Screen?
    private weak var progress: Screen?
    private lazy var extensions = Self.extensions(app.asset("mime-types.txt"))

    init(_ app: ClientApp, account: Account, pages: ClientPages) {
        (self.app, self.account, self.pages) = (app, account, pages)
        staging = URL(fileURLWithPath: app.session.root, isDirectory: true).appendingPathComponent("ExportStaging", isDirectory: true)
        Bundle.module = Bundle(url: app.asset("export")) ?? .main
        DispatchQueue.global(qos: .utility).async { [staging] in _ = ExportStagingDirectory.sweep(root: staging) }
    }

    deinit { stop() }

    var isRunning: Bool { state != nil }

    func stop() { updates.dispose() }

    func show(_ peer: Peer) {
        if state != nil { return showProgress() }
        let folder = Platform.current.workspace.defaultDownloadDirectory
        let screen = pages.make("chat.export", ["folder": ["path": .string(folder)]]) { [weak self] in self?.connect($0) }
        guard let screen else { return }
        pages.show(screen, button: "ChatExport.Export") { [weak self] in
            if case let .record(result) = $0, let settings = ChatExportSettings(result) { self?.start(peer, settings) }
        }
    }

    func start(_ peer: Peer, _ settings: ChatExportSettings) {
        guard state == nil else { return showProgress() }
        box = settings.encrypted ? makeExportPassword().map { ExportPasswordBox(password: $0) } : nil
        guard settings.encrypted == (box != nil) else { return notice("failed", ExportFailure(.password).value) }
        let title = pages.labels.person(peer)
        state = ExportState(kind: .chat(title: title), downloadsMedia: !settings.mediaTypes.isEmpty)
        banner = try? app.screen("export.banner", background: "card", state: ["data": value]) { _ in }
        banner?.emitted = { [weak self] name, _ in
            if name == "showProgress" { self?.showProgress() }
            return true
        }
        app.place(banner, "export")
        app.show(["exporting": .bool(banner != nil)])
        showProgress()
        updates.set((exportChatToHtml(context: context(), peerId: peer.id, peerTitle: title, settings: settings, password: box?.password) |> deliverOnMainQueue).start(next: { [weak self] in self?.apply($0) }))
    }

    private var value: Value { state?.value(password: box?.password) ?? .null }

    private func apply(_ update: ExportUpdate) {
        guard let effects = state?.apply(update) else { return }
        for screen in [banner, progress] { screen?.change(0) { $0.set("data", value) } }
        progress?.send("change", [.string("data")])
        loom_host_redraw()
        effects.forEach(perform)
    }

    private func perform(_ effect: ExportEffect) {
        switch effect {
        case .finish:
            updates.set(nil)
            (state, box) = (nil, nil)
        case let .showPassword(folder): showReady(folder)
        case .hideBanner:
            banner = nil
            app.place(nil, "export")
            app.show(["exporting": false])
        case let .reveal(file): reveal(file)
        case .reportCompleted: notice("completed")
        case let .reportFailure(failure): notice("failed", failure.value)
        }
    }

    private func showProgress() {
        guard progress == nil else { return }
        let box = box
        let screen = pages.make("chat.export.progress", ["data": value]) { [weak self] libraries in
            self?.toasts(libraries)
            libraries.implementAction("ui.publish") { arguments, _ in
                if arguments.first == "cancel" { self?.state?.cancel().forEach { self?.perform($0) } } else { Self.copy(box) }
            }
        }
        guard let screen else { return }
        progress = screen
        pages.show(screen, button: "ChatExport.Cancel", size: CGSize(width: 440, height: box == nil ? 330 : 500))
    }

    private func showReady(_ folder: URL) {
        guard let box else { return }
        let viewer = folder.appendingPathComponent(EncryptedWebExport.viewerFileName)
        let state: [String: Value] = ["saved": .bool(box.copied), "secret": .string(box.password), "viewerName": .string(EncryptedWebExport.viewerFileName), "dataFolderName": .string(EncryptedWebExport.dataFolderName)]
        let screen = pages.make("chat.export.encrypted", state) { [weak self] libraries in
            self?.toasts(libraries)
            libraries.implementAction("ui.publish") { arguments, _ in
                switch arguments.first {
                case "open": openInDefaultBrowser(viewer)
                case "reveal": self?.reveal(viewer)
                default: Self.copy(box)
                }
            }
        }
        if let screen { pages.show(screen, button: "EncryptedExport.Done", size: CGSize(width: 440, height: 430), isAbove: true) }
    }

    private static func copy(_ box: ExportPasswordBox?) {
        guard let box else { return }
        box.copy()
        #if !os(Windows)
        _ = Screen.copy(box.password)
        #endif
    }

    private func reveal(_ file: URL) {
        let workspace = Platform.current.workspace
        if workspace.revealsFiles { workspace.activateFileViewerSelecting([file]) } else { pages.ask(ClientDialog(title: file.lastPathComponent, text: file.path, single: true)) }
    }

    private func notice(_ event: String, _ arguments: Value...) {
        let screen = pages.make("export.account.notice") { [weak self] libraries in
            self?.toasts(libraries)
            libraries.implementAction("ui.done") { _, _ in }
        }
        screen?.send(event, arguments)
    }

    private func toasts(_ libraries: LoomLibraries) {
        libraries.implementAction("ui.toast") { [weak self] arguments, _ in self?.app.toast(arguments.first?.asString ?? "") }
    }

    private func connect(_ libraries: LoomLibraries) {
        libraries.implementAction("ui.pickFolder") { [weak self] arguments, call in
            let request = PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, canCreateDirectories: true)
            Platform.current.filePanels.open(request, host: .floating) { result in
                DispatchQueue.main.async {
                    if case .failed = result { self?.pages.unavailable() }
                    if let folder = result.value?.first { call.send(arguments.first?.asString ?? "", [["path": .string(folder.path)]]) }
                }
            }
        }
        libraries.implementAction("ui.pickCalendarDay") { [weak self] arguments, call in
            self?.pages.pickDay(arguments.last?.asDouble, onlyFuture: false) {
                guard let seconds = $0.asDouble else { return }
                let calendar = Calendar.current, start = calendar.startOfDay(for: Date(timeIntervalSince1970: seconds)), next = calendar.dateInterval(of: .day, for: start)?.end
                call.send(arguments.first?.asString ?? "", [["start": .int(Int(start.timeIntervalSince1970)), "next": next.map { .int(Int($0.timeIntervalSince1970)) } ?? .null]])
            }
        }
    }

    func context() -> ChatExportContext {
        let account = account, engine = TelegramEngine(account: account), labels = pages.labels, extensions = extensions, sample = app.sample, colors = colors
        return ChatExportContext(account: account, stagingRoot: staging, keepsCancelled: false, colors: { colors }, title: labels.person, fileExtension: { extensions[$0] }, serviceText: { message in
            DispatchQueue.main.sync { (labels.service(message) ?? "", []) }
        }, refresh: { peer in
            sample ? .single(true) : engine.peers.fetchAndUpdateCachedPeerData(peerId: peer)
        }, find: { peer, time in
            sample ? account.postbox.transaction { $0.findClosestMessageIdByTimestamp(peerId: peer, timestamp: time) } : engine.messages.searchMessageIdByTimestamp(peerId: peer, threadId: nil, timestamp: time)
        }, history: { peer, anchor, count in
            account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peer, threadId: nil), index: anchor, anchorIndex: anchor, count: count, fixedCombinedReadStates: nil, orderStatistics: [.combinedLocation])
                |> map { $0.0 } |> filter { !$0.isLoading }
        }, status: { _, file in
            account.postbox.mediaBox.resourceStatus(file.resource)
        }, saved: Platform.current.workspace.markDownloaded)
    }

    private var colors: ExportThemeColors {
        func hex(_ name: String) -> String { String(format: "#%06x", (app.window?.ink("palette." + name) ?? .clear).packed >> 8) }
        return ExportThemeColors(background: hex("background"), text: hex("text"), secondaryText: hex("grayText"), accent: hex("accent"), link: hex("link"), surface: hex("grayBackground"), border: hex("border"))
    }

    static func extensions(_ file: URL) -> [String: String] {
        let lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map { $0.split(separator: ":", maxSplits: 1).map(String.init) }
        return Dictionary(lines.compactMap { $0.count == 2 && $0[1] != "application/octet-stream" ? ($0[1], $0[0]) : nil }) { $1 }
    }
}
